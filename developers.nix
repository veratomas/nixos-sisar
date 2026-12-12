# developers.nix — las personas con cuenta en el cluster, en un solo lugar.
#
# Datos, no un módulo (como nodes.nix). De acá salen, en los seis hosts:
#   - la cuenta de cada uno (modules/developers.nix) y AllowUsers (ssh.nix);
#   - con admin = true: wheel, docker, sisar-admins (sisar-tui, polkit,
#     acceso a la base por peer) y root por SSH para desplegar con colmena;
#   - el mapa ident de PostgreSQL (postgresql-server.nix).
#
# Para sumar a alguien: una entrada con un uid nuevo, fijo e igual en todos los
# hosts (los permisos del NFS van por uid), y su clave pública. La clave que
# cuenta es la de la máquina desde donde trabaja: su notebook, o su propio
# ~/.ssh en sisar-server si usa sisar-tui ahí (la consola entra a los nodos
# por SSH con la cuenta de quien la corre).
#
#   ssh-keygen -t ed25519 -C "usuario@equipo" && cat ~/.ssh/id_ed25519.pub
{
  tvera = {
    description = "Tomás Vera";
    uid = 1001;
    admin = true;
    keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIdn6mDpz8+4A/WRhgvlAPoS5dCW0Jl/r1DVJ4SqVRRf tvera"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGkIwE+AMpCVimyLlMZnxhBf/WBfv8DQ7FVXXa0uPxf3 tvera@sisar-server"
       ];
  };
  bpalazzo = {
    description = "Benjamín Palazzo";
    uid = 1002;
    admin = true;
    keys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA0orGoI1XHKV2E7W1nL0UoOHcXeltHwK+c2D5ZFLzTj bpalazzo" ];
  };
  nsivera = {
    description = "Nahuel Sivera";
    uid = 1003;
    admin = true;
    keys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFP8AcesW8CjQYqOFIfGaJMOhD3slXsubHsF4SU9ap86 nsivera" ];
  };
  nlanzarini = {
    description = "Nicolás Lanzarini";
    uid = 1004;
    admin = true;
    keys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHYal+vgLfX5mA60wNMl3m40qJKXJI1tZ3BbAGGcYPro nlanzarini" ];
  };
}
