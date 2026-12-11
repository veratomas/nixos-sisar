# Un nodo de cómputo: monta el árbol central por NFS, tiene su disco de datos
# para jobs/ (exportado a los demás nodos) y corre un scheduler.
#
# El host sólo agrega su hardware, su nombre y sus recursos.
{
  imports = [
    ../modules/base.nix
    ../modules/nfs-client.nix
    ../modules/disco-nodo.nix
    ../modules/storage-nodes.nix
    ../modules/sisar-node.nix
  ];
}
