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
    keys = [ ];
  };
  bpalazzo = {
    description = "Benjamín Palazzo";
    uid = 1002;
    admin = true;
    keys = [ ];
  };
}
