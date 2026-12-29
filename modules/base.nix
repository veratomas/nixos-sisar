# Conjunto de módulos comunes a TODOS los hosts (sisar-server y los nodos de cómputo).
#
# Nota: los overlays (rust-overlay, pkgs.unstable) y nixpkgs.config ya no se
# definen en módulos, sino en flake.nix — es incompatible con colmena.
{ ... }:
{
  imports = [
    ./common.nix
    ./console.nix
    ./sisar-terminal.nix
    ./clitools.nix
    ./networking.nix
    ./hosts-lan.nix
    ./ssh.nix
    ./admins.nix
    ./developers.nix
    ./sisar-admins.nix
    ./locale.nix
    ./docker.nix
    ./postgresql-client.nix
    ./tailscale.nix
    ./sisar-sauron.nix
  ];

}
