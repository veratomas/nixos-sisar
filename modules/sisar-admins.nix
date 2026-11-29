# Las cuentas que administran el cluster, en los seis hosts.
#
# Lo que necesita la consola sisar-tui para que cada administrador la use con
# su propia cuenta —y quede su nombre en admin_actions— en vez de compartir
# `sisar`:
#
#   - el grupo sisar-admins (sisar, tvera, bpalazzo);
#   - systemd-journal, para leer el journal de las unidades del sistema;
#   - la clave SSH de cada uno en su propia cuenta, en todos los hosts: la
#     consola corre en sisar-server y desde ahí consulta los nodos por SSH, así
#     que la clave que cuenta es la que el administrador tiene EN sisar-server
#     (~/.ssh) o la de un agente reenviado (ssh -A), no la de su notebook;
#   - una regla de polkit que deja a sisar-admins hacer `systemctl restart` de
#     las unidades con `restart = "systemctl"` en sisar-cluster.nix, y de
#     ninguna otra. No es sudo: no da nada más que eso.
#
# El acceso a la base (mapa ident de PostgreSQL) va en postgresql-server.nix,
# porque sólo existe en sisar-server.
{
  lib,
  adminKeys,
  ...
}:
let
  cluster = import ../sisar-cluster.nix;

  admins = [ "sisar" ] ++ builtins.attrNames adminKeys;

  restartable = map (u: "${u.name}.service") (
    builtins.filter (u: (u.restart or "no") == "systemctl") (
      cluster.adminUnits.server ++ cluster.adminUnits.compute
    )
  );
in
{
  users.groups.sisar-admins = { };

  # mkMerge, not `//`: `//` is shallow, and tvera's keys would replace his
  # groups instead of joining them.
  users.users = lib.mkMerge [
    (lib.genAttrs admins (_: {
      extraGroups = [
        "sisar-admins"
        "systemd-journal"
      ];
    }))
    (lib.mapAttrs (_: keys: { openssh.authorizedKeys.keys = keys; }) adminKeys)
  ];

  security.polkit.enable = true;
  security.polkit.extraConfig = ''
    // sisar-tui: sisar-admins may restart the admin units, and only restart.
    polkit.addRule(function (action, subject) {
      if (action.id != "org.freedesktop.systemd1.manage-units") return;
      if (!subject.isInGroup("sisar-admins")) return;
      var units = ${builtins.toJSON restartable};
      if (action.lookup("verb") == "restart" && units.indexOf(action.lookup("unit")) >= 0) {
        return polkit.Result.YES;
      }
    });
  '';
}
