{
  imports = [
    ./hardware-configuration.nix
    ../../profiles/compute.nix
  ];

  networking.hostName = "sisar4";

  # Disco de datos: WD8006FFBX (serie C800SHKV), instalado el 2026-10-27.

  # Presupuesto de este nodo para contenedores. RAM suele ser el límite real.
  services.sisar.scheduler.resources = {
    cpuCores = 8;
    ramGb = 16.0;
  };

  boot.loader.grub.enable = true;
  # Por id y no por letra: con el disco de datos enchufado las letras se
  # mueven entre reboots (ver disco-nodo.nix), y /dev/sda podría terminar
  # siendo el disco de datos.
  boot.loader.grub.device = "/dev/disk/by-id/ata-KINGSTON_SA400S37240G_50026B7283003089";
  boot.loader.grub.useOSProber = true;

  system.stateVersion = "25.11";
}
