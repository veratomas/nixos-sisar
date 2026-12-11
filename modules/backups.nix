# Respaldos fuera del disco de datos de sisar-server, en el disco de sisar1.
#
# Se importa en los dos hosts; cada uno toma su mitad por hostName.
#
#   sisar-server  02:30  copia las subidas de ISAT (disco de sistema, sólo root)
#                        a /srv/sisar/backups/isat-uploads, junto al dump.
#                 03:00  postgresqlBackup (postgresql-server.nix): la base
#                        entera, esquemas public (SISAR) e isat (ISAT).
#   sisar1        04:00  copia las dos cosas por NFS a su disco de sistema. Guarda 30
#                        días de dumps; las subidas se acumulan, no se borran.
#
# Sin claves ni contraseñas nuevas: sisar1 lee /srv/sisar/backups como sisar,
# por la ACL de sisar-data.
#
# Restaurar: zcat sisar-AAAA-MM-DD.sql.gz | sudo -u postgres psql sisar
{
  config,
  lib,
  pkgs,
  ...
}:
let
  host = config.networking.hostName;
  staging = "/srv/sisar/backups";
  # En el disco de sistema de sisar1 (sda), no en el de jobs (sdb): otro disco
  # físico, fuera del export NFS y de lo que limpia el scheduler.
  dest = "/var/backups/sisar";
in
lib.mkMerge [
  (lib.mkIf (host == "sisar-server") {
    systemd.services.isat-uploads-backup = {
      description = "Copia las subidas de ISAT junto al dump, para que sisar1 las respalde";
      startAt = "*-*-* 02:30:00";
      unitConfig.RequiresMountsFor = staging;
      path = [ pkgs.rsync ];
      serviceConfig.Type = "oneshot";
      # Sin -p/-o/-g: los archivos toman la ACL por defecto de backups/, que
      # deja leer a sisar-data.
      script = ''
        mkdir -p ${staging}/isat-uploads
        rsync -rt /var/lib/isat/interferogramas/ ${staging}/isat-uploads/
      '';
    };
  })

  (lib.mkIf (host == "sisar1") {
    systemd.tmpfiles.rules = [ "d ${dest} 0700 sisar sisar-data -" ];
    systemd.services.sisar-backup = {
      description = "Copia el dump de la base y las subidas de ISAT al disco de sisar1";
      startAt = "*-*-* 04:00:00";
      unitConfig.RequiresMountsFor = "/srv/sisar";
      path = with pkgs; [
        rsync
        gzip
        findutils
        coreutils
      ];
      serviceConfig = {
        Type = "oneshot";
        User = "sisar";
        Group = "sisar-data";
        UMask = "0077";
      };
      script = ''
        set -euo pipefail
        src=${staging}/postgres/sisar.sql.gz
        mkdir -p ${dest}/postgres ${dest}/isat-uploads

        # Un dump de más de un día quiere decir que falló el de sisar-server:
        # fallar acá también, para que se vea en `systemctl --failed`.
        if [ -z "$(find "$src" -mmin -1440)" ]; then
          echo "$src tiene más de 24 h: revisar postgresqlBackup-sisar en sisar-server" >&2
          exit 1
        fi
        gzip -t "$src"

        out=${dest}/postgres/sisar-$(date +%F).sql.gz
        cp "$src" "$out.tmp"
        mv "$out.tmp" "$out"

        rsync -rt ${staging}/isat-uploads/ ${dest}/isat-uploads/

        find ${dest}/postgres -name 'sisar-*.sql.gz' -mtime +30 -delete
      '';
    };
  })
]
