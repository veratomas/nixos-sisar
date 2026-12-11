# El bot de Telegram, en sisar-server, con el módulo y el paquete del flake de
# SISAR: corre lo commiteado, no un working tree, con su propio python.
#
# Estado (estado_bot.pickle) en /var/lib/sisar-bot; configuración y secretos en
# /etc/sisar/bot.env (root:root 0600), con las variables de bot/README.md.
#
# Un solo bot por TOKEN: correr `python main.py` a mano con el mismo token
# hace que Telegram conteste "Conflict: terminated by other getUpdates".
{ inputs, ... }:
{
  imports = [ inputs.sisar.nixosModules.bot ];

  services.sisar.bot = {
    enable = true;
    package = inputs.sisar.packages.x86_64-linux.sisar-bot;
    environmentFile = "/etc/sisar/bot.env";
  };

  systemd.services.sisar-bot.after = [ "sisar-server.service" ];
}
