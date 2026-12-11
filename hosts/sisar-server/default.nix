{
  imports = [
    ./hardware-configuration.nix
    ../../profiles/server.nix
  ];

  networking.hostName = "sisar-server";

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  system.stateVersion = "25.11";
}
