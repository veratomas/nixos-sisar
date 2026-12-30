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
  carpeta = "sisar-salud";
  inherit (config.services.sisar) sauron tui;
  puertoWeb = 8090;

  # `script`: de dónde puede salir el JavaScript. Las páginas de sisar-tui lo
  # traen en archivos; la de salud lo lleva adentro.
  sitio =
    script: resto:
    {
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
        add_header Content-Security-Policy "default-src 'none'; script-src ${script}; style-src 'self' 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'" always;
      '';
    }
    // resto;
  pagina = nombre: {
    "${nombre}.${domain}" = sitio "'self'" {
      locations."/".proxyPass = "http://127.0.0.1:${toString puertoWeb}/${nombre}/";
    };
  };
in
{
  # ── Console, sauron y la entrada ───────────────────────────────────────────
  systemd.services.sisar-web = {
    description = "Páginas de sisar-tui, sólo lectura (dashboard, sauron, console)";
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

  # ── Salud ──────────────────────────────────────────────────────────────────
  # Cada minuto `sisar-sauron panel` lee los Zarr de /srv/sisar/sauron y escribe
  # una página con los datos adentro; nginx sirve sólo ese archivo.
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

  services.nginx.virtualHosts = lib.mkMerge [
    (pagina "dashboard")
    (pagina "sauron")
    (pagina "console")
    {
      "health.${domain}" = sitio "'unsafe-inline'" {
        root = "/run/${carpeta}";
        locations."/".index = "index.html";
      };
    }
  ];
}
