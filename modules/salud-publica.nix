# modules/salud-publica.nix
#
# https://health.sisar.com.ar: el panel de salud del cluster (SAURON).
#
# Cada minuto `sisar-sauron panel` lee los Zarr de /srv/sisar/sauron y escribe
# una página con los datos adentro; nginx sirve sólo ese archivo. Sólo
# loopback: la publica Cloudflare Tunnel (cloudflared.nix). No hay backend ni
# nada que consultar desde afuera.
#
# Es pública: muestra nombres de equipos, carga y temperaturas; ni direcciones,
# ni trabajos, ni usuarios.
{ config, lib, ... }:
let
  carpeta = "sisar-salud";
  sauron = config.services.sisar.sauron;
in
{
  systemd.services.sisar-salud-panel = {
    description = "Página de salud del cluster (health.sisar.com.ar)";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${lib.getExe sauron.package} --raiz ${sauron.centralRoot} panel /run/${carpeta}/index.html";
      User = "sisar";
      Group = "sisar";
      SupplementaryGroups = [ "sisar-data" ];
      RuntimeDirectory = carpeta;
      # Sin esto systemd borra la carpeta al terminar cada corrida.
      RuntimeDirectoryPreserve = true;
      UMask = "0022";
      Nice = 10;
      TimeoutStartSec = 50;
      NoNewPrivileges = true;
      ProtectSystem = "strict";
    };
  };

  systemd.timers.sisar-salud-panel = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "minutely";
      AccuracySec = "5s";
    };
  };

  services.nginx.virtualHosts."sisar-salud" = {
    listen = [
      {
        addr = "127.0.0.1";
        port = 8009;
      }
    ];
    root = "/run/${carpeta}";
    locations."/".index = "index.html";
    extraConfig = ''
      autoindex off;
      # Redirecciones relativas: ver isat-publico.nix.
      absolute_redirect off;
      add_header Cache-Control "no-cache" always;
      add_header X-Content-Type-Options "nosniff" always;
      add_header X-Frame-Options "DENY" always;
      add_header Referrer-Policy "no-referrer" always;
    '';
  };
}
