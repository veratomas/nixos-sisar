# El API server, en sisar-server.
#
# Comparte sisar-cluster.nix con los nodos: el registry de las imágenes sale de
# ahí, que es la única forma de que no discrepe con lo que bajan los
# schedulers. `userTiers` también vive ahí, pero lo lee solo el servidor: valida
# todos los límites al aceptar (y reintentar) un job, y el scheduler corre lo
# que esté en cola (sesión 27).
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cluster = import ../sisar-cluster.nix;

  dockerRoot = "/srv/sisar/docker";
in
{
  imports = [
    inputs.sisar.nixosModules.server
    inputs.sisar.nixosModules.images
    inputs.sisar.nixosModules.tui
  ];

  services.sisar.server = {
    package = lib.mkDefault inputs.sisar.packages.x86_64-linux.sisar-server;

    centralRoot = lib.mkDefault cluster.centralRoot;
    userTiers = lib.mkDefault cluster.userTiers;
  };

  # SAURON mide el disco central, que es el que leen y escriben los nodos.
  services.sisar.sauron.dataPath = cluster.centralRoot;

  # La consola de administración. Los hosts y sus unidades salen de nodes.nix
  # y de sisar-cluster.nix, los mismos que usa la regla de polkit
  # (sisar-admins.nix): lo que la consola ofrece reiniciar es lo que polkit
  # permite.
  services.sisar.tui = {
    enable = true;
    package = lib.mkDefault inputs.sisar.packages.x86_64-linux.sisar-tui;
    inherit (cluster) centralRoot;
    hosts =
      let
        nodes = import ../nodes.nix;
      in
      map (name: { inherit name; units = cluster.adminUnits.server; }) (builtins.attrNames nodes.server)
      ++ map (name: {
        inherit name;
        compute = true;
        units = cluster.adminUnits.compute;
      }) (builtins.attrNames nodes.compute);
  };

  # El registry y el build de las seis imágenes, una vez por commit de sisar.
  # Sólo los nodos de cómputo pasan el firewall hacia el registry.
  services.sisar.images = {
    enable = true;
    inherit (cluster) registry;
    builder = {
      enable = true;
      clients = builtins.attrValues (import ../nodes.nix).compute;
    };
  };

  # Docker del servidor en el disco de datos, con una política de caché propia.
  #
  # En la raíz (219 GB, con el store y PostgreSQL) quedaban ~31 GB libres, y la
  # GC de BuildKit por defecto quiere 41 GB libres: recortaba la caché a ~20 GB,
  # menos que un juego de imágenes, y cada commit reconstruía las seis en frío
  # (~2 h, y con versiones de conda nuevas). Acá la caché se queda: nunca menos
  # de 100 GB, nunca más de 300 GB, y siempre 500 GB libres en el disco.
  #
  # En el servidor Docker sólo construye: el registry es un servicio, no un
  # contenedor.
  virtualisation.docker.daemon.settings = {
    data-root = dockerRoot;
    builder.gc = {
      enabled = true;
      defaultReservedSpace = "100GB";
      defaultMaxUsedSpace = "300GB";
      defaultMinFreeSpace = "500GB";
    };
  };

  systemd.services.docker = {
    # Sin el disco montado, dockerd armaría una raíz nueva en el disco de
    # sistema, y lo llenaría.
    unitConfig.RequiresMountsFor = [ dockerRoot ];

    # Se crea acá, antes que dockerd, por la ACL por defecto de /srv/sisar
    # (rwx para sisar-data): heredada, cada archivo de cada capa quedaría con
    # esa entrada, visible por NFS.
    preStart = ''
      ${pkgs.coreutils}/bin/install -d -m 0710 -o root -g root ${dockerRoot}
      ${pkgs.acl}/bin/setfacl -b ${dockerRoot}
    '';
  };
}
