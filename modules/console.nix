# Consola, común a TODOS los hosts. Todos son headless: se entra por SSH.
{ pkgs, ... }:
{
  # nushell es el shell de las cuentas (admins.nix, developers.nix).
  environment.systemPackages = [ pkgs.nushell ];

  console = {
    earlySetup = true;
    keyMap = "us";
  };
}
