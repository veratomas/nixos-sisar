{
  imports = [
    ./hardware-configuration.nix
    ../../profiles/compute.nix
    # Los respaldos de la base y de ISAT viven en el disco de este nodo.
    ../../modules/backups.nix
  ];

  networking.hostName = "sisar1";

  # Disco de datos: el WD8006FFBX de reemplazo (serie C800S5TV). El primero que
  # vino estaba fallado (no se leía ni el sector 0) y se retiró el 2026-09-30.

  # Presupuesto de este nodo para contenedores. RAM suele ser el límite real.
  services.sisar.scheduler.resources = {
    cpuCores = 8;
    ramGb = 16.0;
  };

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  system.stateVersion = "25.11";
}
