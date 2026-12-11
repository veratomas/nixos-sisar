# Lo mínimo de todos los hosts. Las herramientas de desarrollo (Rust, Python,
# LSPs, formateadores) no van acá: salen del `nix develop` de cada repo.
{ lib, pkgs, ... }:
{
  # git: los flakes lo necesitan para leer un repo local.
  environment.systemPackages = [ pkgs.git ];

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # allowUnfree se define en flake.nix (junto con los overlays): colmena
  # inyecta nixpkgs.pkgs, y eso prohíbe nixpkgs.config en los módulos.

  documentation.doc.enable = lib.mkDefault false;
  documentation.nixos.enable = lib.mkDefault false;

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };

  nix.optimise = {
    automatic = true;
    dates = [ "weekly" ];
  };
}
