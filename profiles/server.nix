# sisar-server: el disco central (/srv/sisar, exportado por NFS), PostgreSQL,
# la API, el registry y el build de imágenes, el bot, y la página (ISAT +
# nginx + Cloudflare Tunnel).
{
  imports = [
    ../modules/base.nix
    ../modules/nfs-server.nix
    ../modules/disco-sisar.nix
    ../modules/postgresql-server.nix
    ../modules/sisar-master.nix
    ../modules/sisar-bot.nix
    ../modules/nginx.nix
    ../modules/isat.nix
    ../modules/isat-publico.nix
    ../modules/salud-publica.nix
    ../modules/graphify.nix
    ../modules/cloudflared.nix
    ../modules/backups.nix
  ];

  # userTiers y la imagen de resultados salen de sisar-cluster.nix.
  services.sisar.server = {
    enable = true;
    listen = "0.0.0.0:8080";
    openFirewall = true;

    # Los tokens no van al store: archivo root-owned que el servidor lee al
    # arrancar. Rotar uno es editarlo y reiniciar el servicio.
    interfaceTokensFile = "/etc/sisar/interface-tokens.toml";

    inherit (import ../site.nix) kmzBaseUrl;

    # Sin processingDefaults: rige el default del módulo (looks 40×10,
    # connections 3, 30 adquisiciones, red Delaunay, coherencia 0.35).
  };
}
