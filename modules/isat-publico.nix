# modules/isat-publico.nix
#
# La puerta pública de ISAT. Es un sitio de nginx en el 8008 que NO se abre
# en el firewall: llega por loopback y por tailscale0 (interfaz confiable), y
# nginx además sólo atiende a 127.0.0.1 y a galileo (nodes.nix `edge`), el
# reverse proxy con IP pública que termina el TLS y reenvía por la tailnet.
# Lo mismo para la mini app del bot (modules/nginx.nix, puerto 8888).
# Los dos son HTTP plano (el TLS lo pone galileo; el tramo por la tailnet ya va
# cifrado por WireGuard), por eso puertos HTTP alternativos y no 8443.
#
# En la ACL de la tailnet: galileo -> sisar-server:8008,8888 y nada más.
#
# Escucha en 0.0.0.0 y no en la IP de Tailscale a propósito: nginx arranca antes
# de que tailscaled le ponga la dirección a tailscale0, y el bind fallaría. El
# firewall (sólo lo y tailscale0) y el allow/deny de abajo hacen el recorte.
#
# Es una copia ENDURECIDA del sitio de adentro (sisar.com.ar, en la LAN y la
# tailnet), que sigue igual:
#   - /panel y /api/admin/ no existen desde afuera: la administración se hace
#     entrando por la LAN o por Tailscale, nunca por la dirección pública.
#   - /api/login admite pocos intentos por minuto y por dirección (además del
#     freno por cuenta que ya trae ISAT), y la API entera tiene un tope contra
#     inundaciones.
#   - Encabezados de seguridad en las páginas, que nginx servía sin ninguno, y
#     HSTS cuando la conexión original era HTTPS.
#   - La dirección del cliente sale de X-Forwarded-For, y sólo si la manda
#     galileo: sin esto el tope por dirección sería uno solo para todo
#     internet.
#
# `/interno/…` (la ruta del bot) tampoco se pasa: nginx sólo reenvía /api/.
{ lib, ... }:
let
  puerto = 8008;
  galileo = (import ../nodes.nix).edge.galileo;

  # Encabezados de seguridad. nginx no hereda los `add_header` del servidor en
  # una ubicación que define los suyos, así que la ubicación «/» (que además
  # pide revalidar) los repite.
  seguridad = ''
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;
    add_header Permissions-Policy "camera=(), microphone=(), geolocation=()" always;
    add_header Strict-Transport-Security $isat_hsts always;
  '';

  # Las páginas, hojas de estilo y scripts se revalidan siempre (con ETag
  # responde 304 si no cambiaron). Sin esto nginx no manda Cache-Control y el
  # navegador reutiliza su copia un buen rato: tras cada despliegue los
  # usuarios veían la página vieja. Va sólo en «/»: la API trae el suyo
  # (los tiles se cachean) y no hay que pisárselo.
  revalidar = ''
    add_header Cache-Control "no-cache" always;
  '';
  backend = "http://127.0.0.1:8081";
  uuid = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
  webRoot = "/var/www/sisar/frontend";
in
{
  services.nginx = {
    # No anunciar la versión de nginx en cada respuesta.
    serverTokens = lib.mkDefault false;

    appendHttpConfig = ''
      limit_req_zone $binary_remote_addr zone=isat_login:10m rate=6r/m;
      limit_req_zone $binary_remote_addr zone=isat_api:10m rate=100r/s;
      limit_req_status 429;

      # 1 si la conexión TCP viene de loopback o de galileo (antes de real_ip).
      geo $realip_remote_addr $isat_desde_borde {
        default 0;
        127.0.0.1 1;
        ${galileo} 1;
      }

      # HSTS sólo si el cliente llegó por HTTPS (lo dice galileo).
      map $http_x_forwarded_proto $isat_hsts {
        default "";
        https "max-age=31536000";
      }
    '';

    virtualHosts."sisar-publico" = {
      listen = [
        {
          addr = "0.0.0.0";
          port = puerto;
        }
      ];
      root = webRoot;
      locations."/" = {
        index = "index.html";
        extraConfig = seguridad + revalidar;
      };

      extraConfig = ''
        # Sólo loopback (pruebas locales) y galileo. No sirve allow/deny: real_ip
        # corre antes y ellos verían la dirección del cliente de internet. Se
        # mira la de la conexión ($realip_remote_addr, mapa en appendHttpConfig).
        if ($isat_desde_borde = 0) { return 403; }

        set_real_ip_from 127.0.0.1;
        set_real_ip_from ${galileo};
        real_ip_header X-Forwarded-For;
        real_ip_recursive on;

        # Afuera siempre se llega por HTTPS (galileo): la cookie de sesión va
        # Secure acá aunque ISAT no la marque, porque el sitio de la LAN
        # (mismo backend) sigue en HTTP y ahí no podría serlo.
        proxy_cookie_flags ~ secure;

        # Redirecciones relativas (Location: /docs/). Si no, nginx las arma con
        # lo que ve él: http://sisar-publico:8008/..., y el navegador saldría
        # del HTTPS de galileo hacia un nombre y un puerto internos.
        absolute_redirect off;

        # Igual que el sitio de adentro: las subidas llegan a 500 MB.
        client_max_body_size 500m;

        autoindex off;
      '' + seguridad;

      # Los KMZ de SISAR (sesión 24): /kmz/<job>/<token>/<archivo>.kmz sale de
      # results/kmz/<token>/ de ese job y de ningún otro lado. El token es al
      # azar (job_spec.toml `[share]`), así que el enlace no se adivina por el
      # id; borrar el job borra los archivos. Se descarga, no se abre.
      # sisar-server arma esa raíz con `services.sisar.server.kmzBaseUrl`.
      # Entre comillas: las llaves de {8} abrirían un bloque de nginx.
      locations."~ \"^/kmz/(${uuid})/(${uuid})/([A-Za-z0-9_.-]+\\.kmz)$\"" = {
        alias = "/srv/sisar/results/$1/results/kmz/$2/$3";
        extraConfig = ''
          types { }
          default_type application/vnd.google-earth.kmz;
          add_header Content-Disposition "attachment" always;
          add_header Cache-Control "no-cache" always;
        '' + seguridad;
      };

      # Lo que desde afuera no existe.
      locations."^~ /api/admin/".return = "404";
      locations."^~ /panel".return = "404";

      locations."= /api/login" = {
        proxyPass = backend;
        extraConfig = ''
          limit_req zone=isat_login burst=4 nodelay;
        '';
      };

      locations."/api/" = {
        proxyPass = backend;
        extraConfig = ''
          limit_req zone=isat_api burst=300 nodelay;
          # ISAT compara el Origin del navegador con el Host para cortar pedidos de otro
          # sitio (CSRF). galileo tiene que reenviar el Host público tal cual
          # (proxy_set_header Host $host) y servir en el 443, así Origin y Host
          # coinciden sin puerto. Sin esto ISAT ve Host=127.0.0.1:8081 y da 403.
          proxy_set_header Host $host;
          # La dirección REAL del cliente (set_real_ip_from ya la sacó de lo que manda
          # galileo). Se pisa, no se agrega: lo que el cliente escriba en estos
          # encabezados no tiene que llegar a ISAT (freno de intentos por dirección).
          proxy_set_header X-Forwarded-For $remote_addr;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_request_buffering off;
          proxy_read_timeout 600s;
          proxy_send_timeout 600s;
        '';
      };
    };
  };

  # El sitio de adentro (modules/nginx.nix): mismo motivo, sin los encabezados.
  services.nginx.virtualHosts."sisar.com.ar".locations."/".extraConfig = revalidar;
}
