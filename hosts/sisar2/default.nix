{
  imports = [
    ./hardware-configuration.nix
    ../../profiles/compute.nix
  ];

  networking.hostName = "sisar2";

  # Presupuesto de este nodo para contenedores. RAM suele ser el límite real.
  services.sisar.scheduler.resources = {
    cpuCores = 8;
    ramGb = 16.0;
  };

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  system.stateVersion = "25.11";
}
