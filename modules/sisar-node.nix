# El scheduler de un nodo de cómputo.
#
# Trae el módulo del flake de SISAR y le aplica todo lo que vale para la flota,
# desde sisar-cluster.nix. Un host (vía profiles/compute.nix) sólo declara lo
# que es suyo:
#
#   services.sisar.scheduler.resources = { cpuCores = 8; ramGb = 16.0; };
#
# Todo se define con mkDefault, así que un nodo puede apartarse de la flota
# cuando hace falta — un nodo con otro disco y otro minFreeGb, por ejemplo —
# sin que deje de haber un solo lugar donde está el valor común.
#
# `workflows` es el que conviene NO apartar: que workflows.toml resuelva al
# mismo path del store en los seis hosts es lo que hace visible que la flota
# está de acuerdo sobre lo que cuesta cada etapa. Los límites por tier ya no
# son del nodo (sesión 27): los aplica solo el servidor.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cluster = import ../sisar-cluster.nix;
in
{
  imports = [
    inputs.sisar.nixosModules.scheduler
    inputs.sisar.nixosModules.images
  ];

  # ── Recuperación del scheduler tras un arranque sin NFS ────────────────────
  #
  # El problema, visto de verdad en la migración del 2026-09-30: si un nodo
  # arranca mientras sisar-server no exporta, /srv/sisar no se monta, y como
  # sisar-scheduler declara RequiresMountsFor sobre /srv/sisar y sobre su
  # propio jobs/, systemd lo aborta con "Dependency failed".
  #
  # Y ahí se queda. `Restart=` NO cubre este caso: sólo actúa cuando el
  # proceso arrancó y murió, y acá nunca arrancó. El nodo queda arriba, sano y
  # silencioso, con el scheduler apagado — que es la peor forma de fallar,
  # porque no se nota hasta que alguien mira por qué no toma trabajo.
  #
  # No se arregla relajando la dependencia: un scheduler corriendo sin
  # /srv/sisar montado escribiría abajo del punto de montaje vacío, que es
  # exactamente lo que RequiresMountsFor está evitando. Así que la dependencia
  # queda dura y lo que se agrega es un reintento.
  systemd.services.sisar-scheduler-retry = {
    description = "Reintenta arrancar sisar-scheduler si quedó caído por dependencias";
    path = with pkgs; [
      systemd
      coreutils
    ];
    serviceConfig.Type = "oneshot";
    script = ''
      # `disable` o `mask` tienen que poder apagar el scheduler de verdad: si
      # no está enabled, no insistimos. Un `systemctl stop` suelto, en cambio,
      # SÍ se revierte — en un nodo de cómputo el scheduler apagado a mano y
      # olvidado es un problema, no un estado válido. Para bajarlo en serio:
      # systemctl disable --now sisar-scheduler
      [ "$(systemctl is-enabled sisar-scheduler 2>/dev/null)" = "enabled" ] || exit 0

      case "$(systemctl is-active sisar-scheduler 2>/dev/null)" in
        active | activating | reloading) exit 0 ;;
      esac

      # Antes de insistir, comprobar que el share responde. Sin esto el
      # arranque volvería a fallar por lo mismo y llenaríamos el journal de
      # intentos idénticos cada pocos minutos. El timeout es por los montajes
      # `hard`: si el servidor está caído, el acceso espera, no falla rápido.
      if ! timeout 15 ls /srv/sisar >/dev/null 2>&1; then
        echo "/srv/sisar todavía no responde; no se intenta arrancar el scheduler"
        exit 0
      fi

      echo "sisar-scheduler caído y /srv/sisar disponible: arrancando"
      systemctl start sisar-scheduler
    '';
  };

  systemd.timers.sisar-scheduler-retry = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      # OnBootSec por el arranque en frío de todo el cluster: si el nodo gana
      # la carrera contra sisar-server, el primer reintento lo acomoda.
      OnBootSec = "3min";
      OnUnitInactiveSec = "5min";
      Unit = "sisar-scheduler-retry.service";
    };
  };

  services.sisar.scheduler = {
    enable = lib.mkDefault true;
    package = lib.mkDefault inputs.sisar.packages.x86_64-linux.sisar-scheduler;
    logLevel = lib.mkDefault "sisar_scheduler=info,sisar_scheduler::scheduler=debug,shared=info";

    # jobs/ es el disco de datos de 7,3T de cada nodo (disco-nodo.nix).
    storage.minFreeGb = lib.mkDefault 500.0;

    databaseUrl = lib.mkDefault cluster.databaseUrl;
    centralRoot = lib.mkDefault cluster.centralRoot;

    netrcFile = lib.mkDefault cluster.netrcFile;
    cdsapircFile = lib.mkDefault cluster.cdsapircFile;

    workflows = lib.mkDefault cluster.workflows;

    # Con los tiers en 3 GB y x1.5 por reintento, 2 reintentos paraban en 8 GB;
    # snaphu en un AOI grande necesitó 16 (job f61b7526). 4 reintentos llegan
    # solos al techo del nodo: 3 → 5 → 8 → 12 → 16.
    oom.maxRetries = lib.mkDefault 4;
  };

  # La contraseña de la base, fuera de cualquier home: sisar:sisar 0600 (sqlx
  # ignora el archivo si es más abierto). Si no está, sqlx cae a ~/.pgpass.
  systemd.services.sisar-scheduler.environment.PGPASSFILE = "/etc/sisar/pgpass";

  # Las imágenes las construye sisar-server; el nodo las baja antes de
  # arrancar el scheduler, y si no puede, no toma trabajo.
  services.sisar.images = {
    enable = true;
    inherit (cluster) registry;
    puller.enable = true;
  };

  # Cuánto consume y tarda cada etapa de MiaplPy, de todos los jobs, sin
  # lanzar nada a mano: lee los cgroups de los contenedores de este nodo cada
  # 5 s y guarda en /srv/sisar/mediciones/<job>/ (resumen.txt incluido). No
  # toca el scheduler. Ver tools/medir-etapas.sh en el repo de SISAR.
  #
  # Sin RequiresMountsFor, a diferencia del scheduler: si /srv/sisar no
  # responde al arrancar, el script falla y Restart lo reintenta solo, sin
  # quedar abortado por dependencias.
  systemd.services.sisar-mediciones = {
    description = "Consumo y tiempos de cada etapa MiaplPy de este nodo";
    wantedBy = [ "multi-user.target" ];
    after = [ "docker.service" ];
    path = with pkgs; [
      bash
      coreutils
      gawk
      gnused
      gnugrep
      util-linux
      nettools
      docker
    ];
    environment = {
      NODOS = config.networking.hostName;
      DATOS = "${cluster.centralRoot}/mediciones";
    };
    unitConfig.StartLimitIntervalSec = 0;
    serviceConfig = {
      ExecStart = "${pkgs.bash}/bin/bash ${inputs.sisar}/tools/medir-etapas.sh medir todos 5";
      User = "sisar";
      Group = "sisar";
      SupplementaryGroups = [
        "docker"
        "sisar-data"
      ];
      UMask = "0002";
      Restart = "always";
      RestartSec = 30;
      Nice = 10;
    };
  };
}
