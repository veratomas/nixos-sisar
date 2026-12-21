{
  description = "SISAR cluster configuration (flake-based)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    # Sólo para las herramientas del devShell (claude-code va muy rápido).
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    # El código de SISAR: paquetes (sisar-server, sisar-scheduler, los runners)
    # y los módulos de NixOS que los configuran.
    #
    # Los módulos viven en ese repo y no acá a propósito: generan el config.toml
    # que leen los binarios, y mientras estuvieron separados nadie pudo probar
    # el par. sisar-server.nix emitía `server.listen` mientras ServerConfig leía
    # `host` y `port`, serde ignoraba la clave desconocida y el servidor
    # escuchaba en 127.0.0.1 sin un solo error. Ahora el flake de SISAR tiene un
    # check que le pasa el TOML generado a los binarios.
    # git+ssh y no github:, a propósito. El repositorio es privado, y el
    # fetcher `github:` resuelve por la API REST de GitHub, que desde Nix va sin
    # credenciales: un repo privado le devuelve 404, indistinguible de uno que
    # no existe. Con git+ssh usa git, que ya tiene la clave con la que empujás.
    #
    # El ref es explícito para que un cambio de rama por defecto en GitHub no
    # mueva lo que despliega esta configuración.
    sisar.url = "git+ssh://git@github.com/veratomas/sisar?ref=0.5.1";

    # ISAT (página + servidor), desde GitHub como sisar y por el mismo motivo:
    # quien despliega necesita acceso de lectura al repo con su clave, y nada
    # más (ni un clon en algún home ni un alias de ssh). Para actualizar:
    # `nix flake update isat`. El módulo usa los pkgs de este host.
    isat = {
      url = "git+ssh://git@github.com/NicoLanzarini/isat?ref=roles-0.5.1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Colmena como input: necesario para la salida colmenaHive (ver abajo).
    # A propósito NO se hace inputs.nixpkgs.follows: así se aprovecha la caché
    # binaria de colmena en vez de recompilarla desde el fuente.
    colmena.url = "github:zhaofengli/colmena";
  };

  outputs =
    {
      self,
      nixpkgs,
      ...
    }@inputs:
    let
      system = "x86_64-linux";

      # Overlays y config de nixpkgs se definen ACÁ, una sola vez, y no dentro
      # de los módulos.
      #
      # Motivo: colmena pasa `meta.nixpkgs` a cada nodo como `nixpkgs.pkgs`, y
      # el módulo nixpkgs de NixOS prohíbe combinar `nixpkgs.pkgs` con
      # `nixpkgs.overlays` o `nixpkgs.config` (falla la assertion "Your system
      # configures nixpkgs with an externally created instance").
      overlays = [
        # pkgs.unstable.*
        (final: _: {
          unstable = import inputs.nixpkgs-unstable {
            inherit (final.stdenv.hostPlatform) system;
            inherit (final) config;
          };
        })
      ];

      pkgs = import nixpkgs {
        inherit system overlays;
        config.allowUnfree = true;
      };

      # Quién tiene cuenta y quién despliega: developers.nix.

      # Fuente única de la lista de hosts, compartida con modules/hosts-lan.nix
      # y modules/storage-nodes.nix. Agregar un nodo es una línea en nodes.nix.
      nodes = import ./nodes.nix;

      hostNames = builtins.attrNames (nodes.server // nodes.compute);

      # Módulos de un host. Se reutiliza para nixosConfigurations (rebuild
      # local) y para colmena (despliegue remoto), así ambas rutas de
      # evaluación no pueden divergir.
      hostModules = hostName: [ ./hosts/${hostName} ];

      mkHost =
        hostName:
        nixpkgs.lib.nixosSystem {
          inherit pkgs system;
          specialArgs = {
            inherit inputs;
          };
          modules = hostModules hostName;
        };

      # IPs de la LAN, usadas por hosts-lan.nix (dentro de cada sistema) y acá
      # por colmena, para saber a qué host conectarse por SSH. Salen de
      # nodes.nix, igual que hostNames.
      lan = nodes.server // nodes.compute;

      # El deploy completo, en el orden que piden las imágenes: primero
      # sisar-server, que construye y sube las del commit nuevo; después los
      # nodos, que las bajan antes de arrancar el scheduler. Así un build roto
      # deja a los nodos en el commit anterior, y un nodo sólo está fuera de
      # servicio lo que tarda el pull.
      #
      # Sin opciones, los nodos se aplican todos juntos (`colmena apply --on
      # @client`). Eso NO es seguro con tareas corriendo: el apply reinicia
      # sisar-scheduler (su config lleva el tag de las imágenes, que cambia con
      # cada commit) y el scheduler nuevo no adopta los contenedores del
      # anterior; siguen corriendo sin nadie que renueve su lease, a los 90 s
      # la tarea vuelve a ser reclamable y otro nodo la arranca de nuevo sobre
      # el mismo work_dir mientras la vieja sigue escribiendo. Si hay tareas
      # corriendo, el script lo avisa antes de aplicar.
      #
      # Con --drain, los nodos van de a uno: cada uno se drena, se espera a que
      # no tenga tareas corriendo, se aplica, se espera a que el scheduler nuevo
      # se registre con el commit nuevo y se lo devuelve al modo que tenía. Un
      # nodo con una etapa larga (phase_linking tarda días) demora el deploy de
      # ese nodo, no el procesamiento: los libres van primero.
      sisarDeploy = pkgs.writeShellApplication {
        name = "sisar-deploy";
        runtimeInputs = [
          inputs.colmena.packages.${system}.colmena
          pkgs.openssh
          pkgs.coreutils
          pkgs.postgresql
        ];
        text = ''
          usage() {
            echo "uso: sisar-deploy [--drain]"
            echo
            echo "  --drain  nodos de a uno: drenar, esperar 0 tareas corriendo, aplicar,"
            echo "           esperar el commit nuevo y volver al modo anterior. Necesario"
            echo "           para no romper tareas que estén corriendo."
          }
          drain=0
          for arg in "$@"; do
            case "$arg" in
              --drain) drain=1 ;;
              -h|--help) usage; exit 0 ;;
              *) echo "sisar-deploy: opción desconocida: $arg" >&2; usage >&2; exit 2 ;;
            esac
          done

          server="root@${lan.sisar-server}"
          tag="$(nix eval --raw .#nixosConfigurations.sisar-server.config.services.sisar.images.tag)"
          q() { psql -X -q -At -v ON_ERROR_STOP=1 "$@"; }

          # Con --drain hace falta la base: mejor saberlo antes de tocar nada.
          if [ "$drain" = 1 ] && ! q -c "SELECT 1" >/dev/null; then
            echo "sisar-deploy: --drain necesita la base (PGHOST/PGUSER/.pgpass); no se tocó nada" >&2
            exit 1
          fi

          echo "==> 1/3 sisar-server: registry y build de $tag"
          colmena apply --on @server

          # Type=exec: si el commit cambió, el servicio está corriendo; si no
          # cambió, quedó como terminó la vez anterior.
          echo "==> 2/3 esperando el build de $tag"
          deadline=$((SECONDS + 4 * 3600))
          while :; do
            active="$(ssh -o BatchMode=yes "$server" systemctl show sisar-images-build -p ActiveState --value)"
            result="$(ssh -o BatchMode=yes "$server" systemctl show sisar-images-build -p Result --value)"
            state="$active $result"
            case "$state" in
              "inactive success") break ;;
              failed*|"inactive "*)
                echo "sisar-deploy: el build falló ($state); los nodos no se tocaron" >&2
                ssh -o BatchMode=yes "$server" journalctl -u sisar-images-build -n 30 --no-pager >&2
                echo "Para reintentar: systemctl restart sisar-images-build, y de nuevo sisar-deploy" >&2
                exit 1
                ;;
            esac
            [ "$SECONDS" -lt "$deadline" ] || { echo "sisar-deploy: el build lleva más de 4 h" >&2; exit 1; }
            sleep 60
          done

          if [ "$drain" = 0 ]; then
            echo "==> 3/3 nodos de cómputo, todos juntos (sin --drain)"
            if busy="$(q -c "
                SELECT string_agg(claimed_by || ': ' || n, ', ' ORDER BY claimed_by) FROM (
                  SELECT claimed_by, count(*) AS n FROM tasks
                  WHERE state = 'running' AND claimed_by IS NOT NULL GROUP BY claimed_by) s" 2>/dev/null)"; then
              if [ -n "$busy" ]; then
                echo "AVISO: hay tareas corriendo ($busy); el reinicio del scheduler" >&2
                echo "       las deja huérfanas y pueden repetirse. Para evitarlo: sisar-deploy --drain" >&2
              fi
            else
              echo "AVISO: sin acceso a la base, no se pudo ver si hay tareas corriendo" >&2
            fi
            colmena apply --on @client
            exit 0
          fi

          echo "==> 3/3 nodos de cómputo, de a uno y drenados"
          rev="''${tag##*-}"
          actor="sisar-deploy ($(id -un))"
          running() {
            q -v n="$1" <<< "SELECT count(*) FROM tasks WHERE state = 'running' AND claimed_by = :'n'"
          }
          set_mode() { # nodo, modo nuevo, modo anterior
            q -v n="$1" -v to="$2" -v from="$3" -v actor="$actor" -v tag="$tag" <<'SQL'
          BEGIN;
          UPDATE nodes SET mode = :'to', mode_reason = 'sisar-deploy ' || :'tag', mode_by = :'actor'
           WHERE node_id = :'n';
          INSERT INTO admin_actions (actor, command, target, reason, effect, outcome)
          VALUES (:'actor', CASE WHEN :'to' = 'draining' THEN 'drain' ELSE 'undrain' END, :'n',
                  'sisar-deploy ' || :'tag',
                  jsonb_build_object('action', 'mode', 'node', :'n', 'from', :'from', 'to', :'to'), 'ok');
          COMMIT;
          SQL
          }

          # Los que tienen menos tareas corriendo, primero.
          mapfile -t order < <(q -c "
            SELECT n.node_id FROM nodes n
            ORDER BY (SELECT count(*) FROM tasks t WHERE t.state = 'running' AND t.claimed_by = n.node_id),
                     n.node_id")

          current="" prev=""
          restore() {
            if [ -n "$current" ] && [ "$prev" != draining ]; then
              echo "sisar-deploy: interrumpido; $current vuelve a $prev" >&2
              set_mode "$current" "$prev" draining || true
            fi
          }
          trap restore EXIT

          for node in "''${order[@]}"; do
            prev="$(q -v n="$node" <<< "SELECT mode FROM nodes WHERE node_id = :'n'")"
            current="$node"
            [ "$prev" = draining ] || set_mode "$node" draining "$prev"
            echo "--> $node: drenando (estaba $prev)"

            # Dos lecturas en 0 separadas por un poll: una tarea reclamada
            # justo antes del cambio de modo aparece como running después.
            zeros=0 last=""
            while [ "$zeros" -lt 2 ]; do
              n="$(running "$node")"
              if [ "$n" = 0 ]; then
                zeros=$((zeros + 1))
              else
                zeros=0
                [ "$n" = "$last" ] || echo "    $node: $n tarea(s) corriendo, esperando ($(date +%H:%M))"
              fi
              last="$n"
              sleep 30
            done

            echo "--> $node: colmena apply"
            colmena apply --on "$node"

            deadline=$((SECONDS + 3600))
            until [ "$(q -v n="$node" <<< "SELECT rev FROM nodes WHERE node_id = :'n'")" = "$rev" ]; do
              [ "$SECONDS" -lt "$deadline" ] || {
                echo "sisar-deploy: $node no se registró con $rev en 1 h; queda drenado" >&2
                current=""
                exit 1
              }
              sleep 15
            done

            [ "$prev" = draining ] || set_mode "$node" "$prev" draining
            current=""
            echo "--> $node: en $rev, de vuelta a $prev"
          done
        '';
      };
    in
    {
      nixosConfigurations = nixpkgs.lib.genAttrs hostNames mkHost;

      # Colmena evalúa esta salida con `nix eval`.
      #
      # Sin ella cae al evaluador viejo (nix-instantiate + builtins.getFlake),
      # que en Nix 2.21+ falla con:
      #   error: cannot update unlocked flake input 'hive' in pure mode
      # Ver https://github.com/zhaofengli/colmena/issues/259
      colmenaHive = inputs.colmena.lib.makeHive self.outputs.colmena;

      # `nix develop` en este directorio deja colmena (y utilidades de deploy)
      # en el PATH, con la versión que fija flake.lock. Evita depender de que
      # esté instalado en la máquina desde la que se despliega.
      devShells.${system}.default = pkgs.mkShell {
        packages = [
          # La colmena del input, no la de nixpkgs: la salida colmenaHive
          # requiere una versión que use el evaluador nuevo.
          inputs.colmena.packages.${system}.colmena
          pkgs.nixfmt-rfc-style
          pkgs.nix-output-monitor
          pkgs.nil
          # Los hosts son headless y sin herramientas de desarrollo: Claude Code
          # se usa desde acá (`nix develop -c claude`).
          pkgs.unstable.claude-code
          sisarDeploy
        ];
      };

      packages.${system}.sisar-deploy = sisarDeploy;

      # `colmena apply switch` despliega esto a toda la flota (o a un
      # subconjunto con --on / --on @tag) desde una sola máquina.
      colmena =
        {
          meta = {
            nixpkgs = pkgs;
            specialArgs = {
              inherit inputs;
            };
          };

          # Se mezcla en TODOS los nodos.
          #
          # targetUser = "root": las claves de los admins de developers.nix se
          # autorizan para root en modules/ssh.nix (PermitRootLogin =
          # "prohibit-password": sólo clave). Siendo root, colmena no necesita
          # sudo.
          defaults =
            { name, ... }:
            {
              deployment = {
                targetHost = lan.${name};
                targetUser = "root";
                targetPort = 22;
              };
            };
        }
        // nixpkgs.lib.genAttrs hostNames (
          hostName:
          {
            imports = hostModules hostName;
          }
          // (
            if hostName == "sisar-server" then
              { deployment.tags = [ "server" ]; }
            else
              { deployment.tags = [ "client" ]; }
          )
        );
    };
}
