# El bot de Telegram como servicio del sistema, en sisar-server.
#
# Hasta la sesión 20 corría como unidad *transitoria de usuario* de `sisar`
# (`systemd-run --user`): no sobrevivía a un reinicio, y sólo `sisar` podía
# reiniciarla, porque polkit gobierna las unidades del sistema y no el manager
# de usuario de otra cuenta. Como unidad del sistema la reinicia cualquier
# miembro de sisar-admins desde sisar-tui (regla en sisar-admins.nix).
#
# Sigue corriendo lo mismo: `python3 main.py` en el working tree del bot, con el
# python del sistema (python.nix). La salida va al journal, así
# `systemctl status sisar-bot` muestra las últimas líneas y `journalctl -u
# sisar-bot` el resto; PYTHONUNBUFFERED hace que los print lleguen al momento.
# Hasta 2026-12-07 iba a bot/bot.log, que queda como archivo viejo.
#
# AL DESPLEGAR, PRIMERO pará la unidad transitoria:
#
#   systemctl --user stop sisar-bot      # como sisar
#
# Dos bots a la vez hacen que Telegram conteste "Conflict: terminated by other
# getUpdates request". El ExecStartPre de abajo se niega a arrancar mientras
# haya otro `python3 main.py` de sisar corriendo, así que olvidarse deja el
# servicio en `failed`, no dos bots.
{ pkgs, ... }:
let
  botDir = "/home/sisar/sisar-0.4.1/bot";
in
{
  systemd.services.sisar-bot = {
    description = "SISAR Telegram bot";
    wantedBy = [ "multi-user.target" ];
    after = [
      "network-online.target"
      "sisar-server.service"
    ];
    wants = [ "network-online.target" ];

    serviceConfig = {
      User = "sisar";
      Group = "sisar";
      WorkingDirectory = botDir;
      ExecStartPre = "${pkgs.bash}/bin/bash -c '! ${pkgs.procps}/bin/pgrep -u sisar -f \"python3 main.py$\"'";
      ExecStart = "/run/current-system/sw/bin/python3 main.py";
      Environment = "PYTHONUNBUFFERED=1";
      Restart = "on-failure";
      RestartSec = 10;
    };
  };
}
