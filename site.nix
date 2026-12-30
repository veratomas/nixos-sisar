# site.nix — lo que es de ESTA instalación y no de SISAR.
#
# Datos, no un módulo (como nodes.nix, developers.nix y sisar-cluster.nix).
# Instalar SISAR en otro lugar es cambiar este archivo, nodes.nix (qué hosts y
# con qué IP) y developers.nix (quién entra), más el hardware-configuration.nix
# de cada host.
let
  # El dominio público (Cloudflare Tunnel → nginx en sisar-server).
  domain = "sisar.com.ar";
in
{
  inherit domain;
  cloudflareTunnel = "7bdb2048-9b2d-4b18-b595-c19a88248131";

  # Cloudflare Access: el ingreso por mail delante de dashboard, health, sauron
  # y console (modules/dashboard.nix). `audDashboard` es el «Application
  # Audience (AUD) Tag» de esa aplicación; no es secreto. Con null esas cuatro
  # páginas no se publican: el túnel contesta 404.
  access = {
    team = "floral-lab-ae3b";
    audDashboard = "4e26e2d312faf9371b1a5c6fc9f1498f6c7762c5ff63ad8133a3d02ce2e92b5e";
  };

  # Los links que se mandan a los usuarios: los KMZ que arma la API (la ruta la
  # sirve isat-publico.nix) y los del visualizador que arma ISAT.
  kmzBaseUrl = "https://${domain}/kmz";
  publicUrl = "https://${domain}";

  # El bot de Telegram con el que ISAT vincula cuentas.
  telegramBot = "@SISAR_CEDIAC_bot";

  timeZone = "America/Argentina/Buenos_Aires";

  # La LAN del cluster. Las IP de cada host están en nodes.nix.
  lan = {
    cidr = "192.168.0.0/24";
    prefix = 24;
    gateway = "192.168.0.240";
    nameservers = [
      "192.168.0.240"
      "1.1.1.1"
      "8.8.8.8"
    ];
    search = [ "icediac" ];
    # La misma placa en todos los hosts (ip -br link, 2026-12-11). Si un host
    # nuevo trae otra, pasar esto a hosts/<host>.
    iface = "enp3s0";
  };
}
