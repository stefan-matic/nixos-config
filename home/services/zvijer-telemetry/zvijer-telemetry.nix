{ pkgs, ... }:
{
  systemd.user.services.zvijer-telemetry = {
    Unit = {
      Description = "ZVIJER hardware and AI quota readings for Home Assistant";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
      ConditionPathExists = "%h/.config/zvijer-telemetry/webhook-id";
    };
    Service = {
      ExecStart = "${pkgs.python3}/bin/python3 -IB ${./telemetry.py} --key-file %h/.config/zvijer-telemetry/webhook-id";
      Environment = [ "PATH=${pkgs.wireplumber}/bin:/run/current-system/sw/bin" ];
      Restart = "on-failure";
      RestartSec = 15;
      NoNewPrivileges = true;
      UMask = "0077";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
  systemd.user.services.zvijer-desk-music = {
    Unit = {
      Description = "ZVIJER music and DMS lyrics for the Home Assistant Desk view";
      After = [ "graphical-session.target" ];
      PartOf = [ "graphical-session.target" ];
      Conflicts = [ "zvijer-desk-music-preview.service" ];
      ConditionPathExists = "%h/.config/zvijer-telemetry/webhook-id";
    };
    Service = {
      ExecStart = "${pkgs.python3}/bin/python3 -IB ${./desk_music.py}";
      Environment = [ "PATH=${pkgs.systemd}/bin" ];
      Restart = "on-failure";
      RestartSec = 15;
      NoNewPrivileges = true;
      UMask = "0077";
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
