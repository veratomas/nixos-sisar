# Las cuentas que administran el cluster, en los seis hosts.
#
# Lo que necesita la consola sisar-tui para que cada administrador la use con
# su propia cuenta —y quede su nombre en admin_actions— en vez de compartir
# `sisar`:
#
#   - el grupo sisar-admins y systemd-journal (para leer el journal de las
#     unidades del sistema): los developers con admin = true los reciben en
#     developers.nix, junto con su clave SSH en todos los hosts;
#   - una regla de polkit que deja a sisar-admins hacer `systemctl restart` de
#     las unidades con `restart = "systemctl"` en sisar-cluster.nix, y de
#     ninguna otra. No es sudo: no da nada más que eso.
#
# El acceso a la base (mapa ident de PostgreSQL) va en postgresql-server.nix,
# porque sólo existe en sisar-server.
{
  lib,
  ...
}:
let
  cluster = import ../sisar-cluster.nix;

  # Los developers con admin = true ya reciben el grupo en developers.nix.
  admins = [ "sisar" ];

  restartable = map (u: "${u.name}.service") (
    builtins.filter (u: (u.restart or "no") == "systemctl") (
      cluster.adminUnits.server ++ cluster.adminUnits.compute
    )
  );
in
{
  users.groups.sisar-admins = { };

  # shortcut: `sisar` sigue siendo admin mientras la gente entre con esa
  # cuenta; se le saca en el corte de la fase 2 (cuenta de servicio).
  users.users = lib.genAttrs admins (_: {
    extraGroups = [
      "sisar-admins"
      "systemd-journal"
    ];
  });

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
