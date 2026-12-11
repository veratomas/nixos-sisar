# SSH para toda la flota, pensado para uso en red local.
#
# Quién entra sale de ../developers.nix: cada uno con su cuenta y su clave, y
# los admins además como root, que es como despliega colmena
# (deployment.targetUser en flake.nix). Siendo root no hace falta sudo, y el
# journal de sshd registra la huella de la clave: se sabe quién desplegó.
{
  lib,
  pkgs,
  ...
}:
let
  developers = import ../developers.nix;
  nodes = import ../nodes.nix;
  adminKeys = lib.concatMap (d: d.keys) (lib.attrValues (lib.filterAttrs (_: d: d.admin) developers));

  # shortcut: la clave compartida, cuya mitad privada está en
  # /home/sisar/.ssh/id_ed25519 (cualquiera que entre como sisar puede
  # desplegar como root). Se saca en el corte de la fase 2, cuando cada admin
  # despliegue con la suya.
  sharedKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN29w53IjJVwhY7BG9tkoZEYb9DEGc/812dxYJ2kJcvz veratomas.sf@gmail.com";
in
{
  services.openssh = {
    enable = true;
    ports = [ 22 ];
    openFirewall = true;
    settings = {
      # shortcut: se apaga en el corte de la fase 2, cuando todos hayan entrado
      # con su clave.
      PasswordAuthentication = true;
      KbdInteractiveAuthentication = false;
      AllowUsers = [
        "sisar"
        "root"
      ]
      ++ lib.attrNames developers;
      UseDns = true;
      X11Forwarding = false; # sin entorno gráfico
      PermitRootLogin = "prohibit-password";
    };
  };

  programs.ssh.knownHosts = lib.mapAttrs (name: publicKey: {
    inherit publicKey;
    extraHostNames = [ (nodes.server // nodes.compute).${name} ];
  }) nodes.hostKeys;

  users.users.root.openssh.authorizedKeys.keys = adminKeys ++ [ sharedKey ];
  users.users.sisar.openssh.authorizedKeys.keys = [ sharedKey ];

  # Sin `User`: cada uno entra a los nodos con su propia cuenta, sisar-tui
  # incluido (así queda su nombre en el journal y en admin_actions).
  programs.ssh.extraConfig = ''
    Host sisar1 sisar2 sisar3 sisar4 sisar-server
      ForwardX11 no
  '';

  # mosh: sesiones SSH que sobreviven cortes de red (abre sus puertos UDP solo).
  programs.mosh.enable = true;

  environment.systemPackages = with pkgs; [
    rsync
  ];
}
