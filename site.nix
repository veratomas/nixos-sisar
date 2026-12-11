# site.nix — lo que es de ESTA instalación y no de SISAR.
#
# Datos, no un módulo (como nodes.nix, developers.nix y sisar-cluster.nix).
# Instalar SISAR en otro lugar es cambiar este archivo, nodes.nix (qué hosts y
# con qué IP) y developers.nix (quién entra), más el hardware-configuration.nix
# de cada host.
{
  # El dominio público (Cloudflare Tunnel → nginx en sisar-server).
  domain = "sisar.com.ar";
  cloudflareTunnel = "7bdb2048-9b2d-4b18-b595-c19a88248131";

  # Raíz pública de los links de KMZ que arma la API. Hoy una dirección de
  # Tailscale; el sitio público ya sirve la misma ruta en https://${domain}/kmz
  # (isat-publico.nix), así que es candidata a cambiar.
  kmzBaseUrl = "https://sisar-server.tail7bbeb7.ts.net:10000/kmz";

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
