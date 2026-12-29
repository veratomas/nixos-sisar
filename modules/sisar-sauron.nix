# SAURON en todos los equipos: la salud de cada uno, cada 5 s, en
# /srv/sisar/sauron/salud-AAAA-MM.zarr, y el comando `sisar-sauron resumen <job>`.
# El servicio está en el repo de SISAR (docs/0.4.1/sauron.md). Cada perfil sólo
# dice cuál es su disco de datos: `services.sisar.sauron.dataPath`.
{
  inputs,
  ...
}:
{
  imports = [ inputs.sisar.nixosModules.sauron ];

  services.sisar.sauron = {
    enable = true;
    package = inputs.sisar.packages.x86_64-linux.sisar-sauron;
    inherit (import ../sisar-cluster.nix) centralRoot;
  };
}
