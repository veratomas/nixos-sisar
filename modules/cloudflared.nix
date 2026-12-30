# modules/cloudflared.nix
#
# Cloudflare Tunnel: la única entrada desde internet a sisar-server.
#
#   https://sisar.com.ar          -> 127.0.0.1:8008  (ISAT público, isat-publico.nix)
#   https://miniapp.sisar.com.ar  -> 127.0.0.1:8888  (mini app del bot, nginx.nix)
#   https://{dashboard,health,sauron,console}.sisar.com.ar
#                                 -> 127.0.0.1:8009  (dashboard.nix), sólo con ingreso
#
# cloudflared abre conexiones SALIENTES a Cloudflare (7844, QUIC o HTTP/2; ya
# se verificó que la red las deja pasar) y Cloudflare le manda las visitas por
# ahí. sisar-server no escucha nada hacia afuera: los sitios están sólo en
# loopback. El TLS lo pone Cloudflare (Full SSL no hace falta: el túnel ya va
# cifrado).
#
# Túnel administrado localmente: qué nombre va a qué puerto vive acá, no en el
# panel de Cloudflare.
#
# ── Puesta en marcha (una vez) ─────────────────────────────────────────────
#
# 0. sisar.com.ar tiene que estar como zona en Cloudflare (nameservers de
#    Cloudflare cargados en NIC.ar).
# 1. Como sisar, en sisar-server (abre el navegador para autorizar la zona y
#    deja ~/.cloudflared/cert.pem):
#      cloudflared tunnel login
#      cloudflared tunnel create sisar        # imprime el UUID y crea ~/.cloudflared/<UUID>.json
#      cloudflared tunnel route dns sisar sisar.com.ar
#      cloudflared tunnel route dns sisar miniapp.sisar.com.ar
#      (y lo mismo con dashboard, health, sauron y console)
# 2. Las credenciales a /etc/sisar, sólo root (no van al store):
#      sudo install -D -m 0400 -o root -g root ~/.cloudflared/<UUID>.json \
#        /etc/sisar/cloudflared/<UUID>.json
#      rm ~/.cloudflared/<UUID>.json
#    cert.pem sólo hace falta para crear, borrar o rutear túneles: puede
#    quedar en ~/.cloudflared o borrarse; el servicio no lo usa.
# 3. Poner el UUID en `tunnelId` abajo, git add, rebuild. Mientras sea null el
#    servicio no existe, así que este módulo se puede aplicar antes.
#
# En el panel de Cloudflare: SSL/TLS -> "Always Use HTTPS". HSTS ya lo manda
# nginx (isat-publico.nix) cuando la visita llegó por HTTPS.
#
# Límites del plan Free que importan acá: cuerpo de pedido de hasta 100 MB y
# 100 s de espera por respuesta (error 524). Las subidas manuales de
# interferogramas se van a desactivar en ISAT; lo demás es chico.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # UUID del túnel (`cloudflared tunnel create sisar`), en ../site.nix.
  # null = apagado.
  inherit (import ../site.nix) domain;
  site = import ../site.nix;
  tunnelId = site.cloudflareTunnel;

  # Las páginas con ingreso. El mail lo pide Cloudflare Access, pero eso se
  # configura en su panel: si ahí se borrara o quedara mal, la página saldría
  # abierta. Con `access.required` es cloudflared, acá, el que comprueba la
  # firma del ingreso en cada pedido y contesta 403 sin ella.
  conIngreso = nombre: {
    hostname = "${nombre}.${domain}";
    service = "http://127.0.0.1:8009";
    originRequest.access = {
      required = true;
      teamName = site.access.team;
      audTag = [ site.access.audDashboard ];
    };
  };

  configuracion = pkgs.writeText "cloudflared.yml" (
    builtins.toJSON {
      tunnel = tunnelId;
      credentials-file = "/run/credentials/cloudflared-tunnel-${tunnelId}.service/credentials.json";
      ingress = [
        {
          hostname = domain;
          service = "http://127.0.0.1:8008";
        }
        {
          hostname = "miniapp.${domain}";
          service = "http://127.0.0.1:8888";
        }
      ]
      ++ lib.optionals (site.access.audDashboard != null) (
        map conIngreso [
          "dashboard"
          "health"
          "sauron"
          "console"
        ]
      )
      # Cualquier otro nombre que apunte al túnel: 404, nunca el sitio interno.
      ++ [ { service = "http_status:404"; } ];
    }
  );
in
{
  # El CLI, para los pasos de arriba y para `cloudflared tunnel info sisar`.
  environment.systemPackages = [ pkgs.cloudflared ];

  services.cloudflared = lib.mkIf (tunnelId != null) {
    enable = true;
    tunnels.${tunnelId} = {
      # String y no path de Nix: un path copiaría el secreto al store.
      credentialsFile = "/etc/sisar/cloudflared/${tunnelId}.json";
      default = "http_status:404";
    };
  };

  # El módulo de NixOS no conoce `originRequest.access`: del servicio que arma
  # se reemplaza sólo el archivo de configuración.
  systemd.services."cloudflared-tunnel-${toString tunnelId}" = lib.mkIf (tunnelId != null) {
    serviceConfig.ExecStart = lib.mkForce "${lib.getExe config.services.cloudflared.package} tunnel --config=${configuracion} --no-autoupdate run";
  };
}
