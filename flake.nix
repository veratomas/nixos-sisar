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
            config = final.config // { allowBroken = true; };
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

      # "sisar1=192.168.0.242 sisar2=…", para los loops de sisar-deploy.
      computeNodes = pkgs.lib.concatStringsSep " " (
        pkgs.lib.mapAttrsToList (name: ip: "${name}=${ip}") nodes.compute
      );

      # El deploy completo, en el orden que piden las imágenes: primero
      # sisar-server, que construye y sube las del commit nuevo; después los
      # nodos, que las bajan antes de arrancar el scheduler. Así un build roto
      # deja a los nodos en el commit anterior, y un nodo sólo está fuera de
      # servicio lo que tarda el pull.
      #
      # El switch no reinicia sisar-scheduler (restartIfChanged = false en el
      # módulo de sisar): lo arrancaría recién después del pull de las imágenes
      # nuevas, minutos, y el lease de sus tareas dura 90 s. Este script lo
      # reinicia en cada nodo después del apply, con el pull ya hecho: son
      # segundos. Con tareas corriendo es seguro y no hay drain: el scheduler
      # nuevo retoma los contenedores que dejó el anterior antes de reclamar
      # nada (adopt_left_containers, sisar a partir de este cambio) y el nodo
      # sigue tomando trabajo.
      sisarDeploy = pkgs.writeShellApplication {
        name = "sisar-deploy";
        runtimeInputs = [
          inputs.colmena.packages.${system}.colmena
          pkgs.openssh
          pkgs.coreutils
          pkgs.postgresql
        ];
        text = ''
          server="root@${lan.sisar-server}"
          tag="$(nix eval --raw .#nixosConfigurations.sisar-server.config.services.sisar.images.tag)"
          rev="''${tag##*-}"
          q() { psql -X -q -At -v ON_ERROR_STOP=1 "$@"; }

          # El reinicio de los schedulers se pide por la base: sin acceso, mejor
          # saberlo antes de tocar nada.
          q -c "SELECT 1" >/dev/null || {
            echo "sisar-deploy: sin acceso a la base (PGHOST/PGUSER/.pgpass); no se tocó nada" >&2
            exit 1
          }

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

          echo "==> 3/3 nodos de cómputo"
          colmena apply --on @client

          # Reinicio inmediato del scheduler de cada nodo que no está en $rev:
          # el pull ya terminó, así que vuelve en segundos y retoma los
          # contenedores del proceso anterior antes de que venza su lease.
          echo "==> reiniciando los schedulers (retoman lo que está corriendo)"
          since="$(date '+%Y-%m-%d %H:%M:%S')"
          for entry in ${computeNodes}; do
            node="''${entry%%=*}" ip="''${entry#*=}"
            node_rev="$(q -v n="$node" <<< "SELECT coalesce(rev, '-') FROM nodes WHERE node_id = :'n'")"
            if [ "$node_rev" = "$rev" ]; then
              echo "    $node: ya en $rev"
              continue
            fi
            ssh -o BatchMode=yes "root@$ip" systemctl restart sisar-scheduler &
          done
          wait

          # Cada uno se registra con el commit nuevo en cuanto arranca.
          deadline=$((SECONDS + 120))
          until [ "$(q -v rev="$rev" <<< "SELECT count(*) FROM nodes WHERE rev IS DISTINCT FROM :'rev'")" = 0 ]; do
            [ "$SECONDS" -lt "$deadline" ] || {
              echo "sisar-deploy: hay nodos que no volvieron con $rev en 2 min:" >&2
              q -v rev="$rev" <<< "SELECT node_id || ' en ' || coalesce(rev, '?') FROM nodes WHERE rev IS DISTINCT FROM :'rev'" >&2
              exit 1
            }
            sleep 3
          done

          for entry in ${computeNodes}; do
            node="''${entry%%=*}" ip="''${entry#*=}"
            adopted="$(ssh -o BatchMode=yes "root@$ip" journalctl -u sisar-scheduler --since "'$since'" -o cat --no-pager \
              | grep -v -e 'not adopting' | grep -c -e 'adopting a container' || true)"
            refused="$(ssh -o BatchMode=yes "root@$ip" journalctl -u sisar-scheduler --since "'$since'" -o cat --no-pager \
              | grep -e 'not adopting' || true)"
            echo "    $node: en $rev, $adopted contenedor(es) retomado(s)"
            [ -z "$refused" ] || while IFS= read -r line; do echo "      $line"; done <<< "$refused"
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
