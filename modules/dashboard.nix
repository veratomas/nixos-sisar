# modules/dashboard.nix
#
# Las páginas internas de SISAR, para verlas desde afuera sin SSH:
#
#   dashboard.sisar.com.ar   la entrada, con los enlaces a las otras tres
#   health.sisar.com.ar      salud de los equipos (SAURON)
#   sauron.sisar.com.ar      las series de consumo de cada job
#   console.sisar.com.ar     lo que muestra sisar-tui, sólo para mirar
#
# Muestran datos confidenciales (usuarios, trabajos, registros). Ninguna tiene
# ingreso propio: escuchan sólo en loopback, Cloudflare Access pide la
# confirmación por mail y el túnel la comprueba en cada pedido
# (cloudflared.nix, site.nix `access`).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (import ../site.nix) domain;
  inherit (config.services.sisar) sauron tui;
  puertoWeb = 8090;
  puertoSalud = 8091;

  pagina = nombre: {
    "${nombre}.${domain}" = {
      listen = [
        {
          addr = "127.0.0.1";
          port = 8009;
        }
      ];
      extraConfig = ''
        # Redirecciones relativas: ver isat-publico.nix.
        absolute_redirect off;
        add_header Cache-Control "no-store" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header Referrer-Policy "no-referrer" always;
        add_header Content-Security-Policy "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" always;
      '';
      locations."/".proxyPass = "http://127.0.0.1:${toString puertoWeb}/${nombre}/";
    };
  };
in
{
  # ── Las páginas ────────────────────────────────────────────────────────────
  systemd.services.sisar-web = {
    description = "Páginas de sisar-tui, sólo lectura (dashboard, health, sauron, console)";
    wantedBy = [ "multi-user.target" ];
    # du, el journal, systemctl show y ssh a los nodos: lo mismo que la consola.
    path = [
      pkgs.bash
      config.programs.ssh.package
    ];
    environment.XDG_CACHE_HOME = "/var/cache/sisar-web";
    serviceConfig = {
      ExecStart = "${lib.getExe tui.package} --config ${tui.generatedConfig} --web 127.0.0.1:${toString puertoWeb}";
      # La cuenta con la clave de los nodos y lectura del journal.
      User = "sisar";
      CacheDirectory = "sisar-web";
      Restart = "always";
      RestartSec = 5;
      Nice = 5;
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = "read-only";
      ProtectSystem = "strict";
    };
  };

  # ── Datos de salud ─────────────────────────────────────────────────────────
  # Lee los Zarr de /srv/sisar/sauron y le da a la página de health sólo el
  # tramo que tiene a la vista. En la caché quedan los tramos ya terminados: se
  # puede borrar, se rehacen.
  systemd.services.sisar-salud-web = {
    description = "Datos de salud del cluster para health.sisar.com.ar";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = "${lib.getExe sauron.package} --raiz ${sauron.centralRoot} web --puerto ${toString puertoSalud} --cache /var/cache/sisar-salud";
      User = "sisar";
      Group = "sisar";
      SupplementaryGroups = [ "sisar-data" ];
      CacheDirectory = "sisar-salud";
      Restart = "always";
      RestartSec = 5;
      Nice = 5;
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
    };
  };

  services.nginx.virtualHosts = lib.mkMerge [
    (pagina "dashboard")
    (pagina "health")
    (pagina "sauron")
    (pagina "console")
    { "health.${domain}".locations."/api/".proxyPass = "http://127.0.0.1:${toString puertoSalud}/api/"; }
  ];
}
