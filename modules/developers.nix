# Una cuenta por persona, generada de ../developers.nix (ver ahí qué da
# `admin`). La cuenta de servicio `sisar` está en admins.nix.
{
  lib,
  pkgs,
  ...
}:
let
  developers = import ../developers.nix;
in
{
  users.users = lib.mapAttrs (name: d: {
    isNormalUser = true;
    inherit (d) description uid;
    group = name;
    shell = pkgs.nushell;
    extraGroups = [
      "sisar-data"
    ]
    ++ lib.optionals d.admin [
      "wheel"
      "docker"
      "sisar-admins"
      "systemd-journal"
    ];
    openssh.authorizedKeys.keys = d.keys;
  }) developers;

  users.groups = lib.mapAttrs (_: d: { gid = d.uid; }) developers;
}
