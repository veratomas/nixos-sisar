# modules/isat-publico.nix
#
# La puerta pública de ISAT: https://sisar.com.ar. Es un sitio de nginx en
# 127.0.0.1:8008, sólo loopback: lo publica Cloudflare Tunnel
# (modules/cloudflared.nix), que termina el TLS en Cloudflare y entra por una
# conexión SALIENTE de cloudflared. No hay ningún puerto abierto hacia afuera,
# ni en la LAN ni en la tailnet. Lo mismo para la mini app del bot
# (https://miniapp.sisar.com.ar, modules/nginx.nix, 127.0.0.1:8888).
# HTTP plano: el TLS lo pone Cloudflare y el tramo hasta acá es local.
#
# Es una copia ENDURECIDA del sitio de adentro (sisar.com.ar, en la LAN y la
# tailnet), que sigue igual:
#   - /panel y /api/admin/ existen también desde afuera (desde el 2026-12-11,
#     ISAT 0006), con tope propio, confirmación en Telegram de lo grave,
#     avisos a los admins y Cloudflare Access delante (ver más abajo).
#   - Los POST de ingreso (/api/auth/: pedir un ingreso por Telegram, pegar
#     un token del bot) admiten pocos intentos por minuto y por dirección; la
#     API entera tiene un tope contra inundaciones. La llave maestra
#     (/api/auth/llave) no existe desde afuera.
#   - Encabezados de seguridad en las páginas, que nginx servía sin ninguno, y
#     HSTS cuando la conexión original era HTTPS.
#   - La dirección del cliente sale de CF-Connecting-IP, que pone Cloudflare:
#     cloudflared llega desde 127.0.0.1, y sin esto el tope por dirección sería
#     uno solo para todo internet. Se confía en el encabezado porque al 8008
#     sólo llega loopback.
#
# `/interno/…` (la ruta del bot) tampoco se pasa: nginx sólo reenvía /api/.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  puerto = 8008;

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

  # Las páginas se revalidan siempre. Sin esto nginx no manda Cache-Control y
  # el navegador reutiliza su copia un buen rato: tras cada despliegue los
  # usuarios veían la página vieja. Va sólo en «/»: la API trae el suyo
  # (los tiles se cachean) y no hay que pisárselo.
  #
  # Lo que las páginas cargan (scripts, hojas de estilo, tipografías, fotos)
  # lleva en la dirección una huella de su contenido (?v=…, la pone
  # versionar-frontend.sh) y el navegador lo guarda un año: si el archivo
  # cambia, cambia la dirección. $isat_cache sale de la lista exacta de
  # archivo + huella de esta versión (`listaCache`); a cualquier otra
  # cosa le toca «no-cache», así que una huella vieja nunca deja guardado un
  # archivo que no es el suyo. Además, Cloudflare también los guarda: salen de
  # su nodo más cercano a la persona y no de acá.
  #
  # Sin ETag ni If-Modified-Since: la página sale del store, donde todos los
  # archivos tienen la misma fecha (1970). nginx arma el ETag con fecha+tamaño,
  # así que un archivo que cambia sin cambiar de tamaño daría el mismo ETag y
  # el navegador se quedaría con el viejo (304). Se baja entero cada vez.
  revalidar = ''
    add_header Cache-Control $isat_cache always;
    etag off;
    if_modified_since off;
  '';
  backend = "http://127.0.0.1:8081";

  # Lo que ISAT tiene que recibir en TODO pedido a la API, también en
  # /api/auth/ (que tiene su propia ubicación por el freno de intentos):
  #   - Host: ISAT compara el Origin del navegador con el Host para cortar
  #     pedidos de otro sitio (CSRF). cloudflared reenvía el Host público tal
  #     cual (sisar.com.ar, sin puerto), así Origin y Host coinciden. Sin esto
  #     ISAT ve Host=127.0.0.1:8081 y da 403 «petición de otro origen».
  #   - La dirección REAL del cliente (real_ip ya la sacó de CF-Connecting-IP).
  #     Se pisa, no se agrega: lo que el cliente escriba en estos encabezados no
  #     tiene que llegar a ISAT (freno de intentos por dirección).
  cabecerasBackend = ''
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Real-IP $remote_addr;
  '';
  uuid = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
  # La misma página que el sitio de adentro: la empaquetada (modules/isat.nix).
  webRoot = config.services.isat.frontend;
  # La lista de lo que el navegador puede guardar (data/cache-nginx.map, la arma
  # versionar-frontend.sh), con las claves escritas sin comillas ni espacios:
  # «"/css/base.css 4d4b983807"» pasa a «/css/base.css//4d4b983807». gixy, el
  # revisor con el que NixOS arma nginx.conf, lee cada archivo incluido como si
  # fuera una lista de directivas y no acepta que una línea empiece con comillas.
  # Con «//» no hay confusión posible: nginx junta las barras repetidas en $uri.
  # Lo que no tenga exactamente esa forma se saltea (queda en «no-cache»), y si la
  # página no trae la lista, sale vacía y todo queda como antes.
  listaCache = pkgs.runCommand "isat-cache-nginx.conf" { } ''
    : > $out
    if [ -f ${webRoot}/data/cache-nginx.map ]; then
      sed -nE 's|^"(/[A-Za-z0-9._/+-]+) ([0-9a-f]+)" ("[^"]*";)$|\1//\2 \3|p' \
        ${webRoot}/data/cache-nginx.map > $out
    fi
  '';
in
{
  services.nginx = {
    # No anunciar la versión de nginx en cada respuesta.
    serverTokens = lib.mkDefault false;

    # Las claves de la lista de abajo (ruta + huella) no entran en los 64 bytes
    # de fábrica.
    mapHashBucketSize = 128;

    appendHttpConfig = ''
      # Qué puede guardar el navegador: ver `revalidar`.
      map "$uri//$arg_v" $isat_cache {
        default "no-cache";
        include ${listaCache};
      }

      # Sólo los POST cuentan para el freno de ingreso: mientras espera la
      # confirmación en Telegram, la página consulta GET /api/auth/telegram/status
      # cada pocos segundos, y eso no tiene que gastar intentos. Clave vacía =
      # sin límite.
      map $request_method $isat_ingreso_clave {
        POST $binary_remote_addr;
        default "";
      }
      limit_req_zone $isat_ingreso_clave zone=isat_login:10m rate=6r/m;
      limit_req_zone $binary_remote_addr zone=isat_api:10m rate=100r/s;
      # La administración (0006): pocos pedidos por persona.
      limit_req_zone $binary_remote_addr zone=isat_admin:10m rate=10r/s;
      limit_req_status 429;

      # HSTS sólo si el cliente llegó por HTTPS (Cloudflare manda
      # X-Forwarded-Proto y cloudflared lo pasa tal cual).
      map $http_x_forwarded_proto $isat_hsts {
        default "";
        https "max-age=31536000";
      }
    '';

    virtualHosts."sisar-publico" = {
      listen = [
        {
          addr = "127.0.0.1";
          port = puerto;
        }
      ];
      root = webRoot;
      locations."/" = {
        index = "index.html";
        extraConfig = seguridad + revalidar;
      };

      extraConfig = ''
        set_real_ip_from 127.0.0.1;
        real_ip_header CF-Connecting-IP;

        # Afuera siempre se llega por HTTPS (Cloudflare): la cookie de sesión va
        # Secure acá aunque ISAT no la marque, porque el sitio de la LAN
        # (mismo backend) sigue en HTTP y ahí no podría serlo.
        proxy_cookie_flags ~ secure;

        # Redirecciones relativas (Location: /docs/). Si no, nginx las arma con
        # lo que ve él: http://sisar-publico:8008/..., y el navegador saldría
        # del HTTPS de Cloudflare hacia un nombre y un puerto internos.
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

      # La administración, también desde afuera (ISAT 0006, 2026-12-11). Los
      # permisos los controla ISAT en cada pedido; lo grave (dar o quitar
      # admin, dar developer, bloquear) además se confirma con un botón en el
      # bot desde el Telegram de quien lo pidió, y los admins reciben por el
      # bot cada cambio de rango. De un ingreso se entera sólo quien entró.
      # Encima, Cloudflare Access (configurado en Cloudflare, no acá) pide un
      # login propio antes de /api/admin, /panel y /configuracion.html.
      # Un tope propio, más estricto que el de la API: el panel hace pocos
      # pedidos, y una prueba automática se frena enseguida.
      locations."^~ /api/admin/" = {
        proxyPass = backend;
        extraConfig = ''
          limit_req zone=isat_admin burst=40 nodelay;
          proxy_request_buffering off;
          proxy_read_timeout 600s;
          proxy_send_timeout 600s;
        '' + cabecerasBackend;
      };
      locations."^~ /panel" = {
        proxyPass = backend;
        extraConfig = ''
          limit_req zone=isat_admin burst=40 nodelay;
        '' + seguridad + cabecerasBackend;
      };
      # En producción ISAT ni la habilita (se niega a arrancar con
      # ISAT_LLAVE_MAESTRA); acá se cierra igual.
      locations."^~ /api/auth/llave".return = "404";

      # El ingreso: sólo Telegram (ISAT ya no tiene /api/login con contraseña).
      # Sin el tope general de la API: el de ingreso alcanza.
      locations."^~ /api/auth/" = {
        proxyPass = backend;
        extraConfig = ''
          limit_req zone=isat_login burst=4 nodelay;
        '' + cabecerasBackend;
      };

      locations."/api/" = {
        proxyPass = backend;
        extraConfig = ''
          limit_req zone=isat_api burst=300 nodelay;
          proxy_request_buffering off;
          proxy_read_timeout 600s;
          proxy_send_timeout 600s;
        '' + cabecerasBackend;
      };
    };
  };

  # El sitio de adentro (modules/nginx.nix): mismo motivo, sin los encabezados.
  services.nginx.virtualHosts.${(import ../site.nix).domain}.locations."/".extraConfig = revalidar;
}
