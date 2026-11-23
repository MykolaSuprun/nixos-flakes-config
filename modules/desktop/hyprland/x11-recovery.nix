_: {
  flake.modules.homeManager.hyprland = {
    config,
    lib,
    pkgs,
    ...
  }: let
    recovery = pkgs.writeShellScriptBin "hyprland-x11-recover" ''
      exec ${pkgs.python3}/bin/python3 ${../../../scripts/hyprland-x11-recover.py}
    '';
  in {
    config = lib.mkIf config.hyprconf.hyprland.enable {
      home.packages = [recovery];
      systemd.user.services.hyprland-x11-recover = {
        Unit = {
          Description = "Recover a missing X11 socket using the verified live Hyprland listener";
          PartOf = ["graphical-session.target"];
          After = ["graphical-session.target"];
          StartLimitIntervalSec = 0;
        };
        Service = {
          Type = "oneshot";
          ExecStart = "${recovery}/bin/hyprland-x11-recover";
          TimeoutStartSec = 5;
          UMask = "0077";
        };
        Install.WantedBy = ["graphical-session.target"];
      };
      systemd.user.paths.hyprland-x11-recover = {
        Unit = {
          Description = "Watch for removed XWayland socket names";
          PartOf = ["graphical-session.target"];
          After = ["graphical-session.target"];
        };
        Path = {
          PathChanged = "/tmp/.X11-unix";
          Unit = "hyprland-x11-recover.service";
          TriggerLimitIntervalSec = 0;
        };
        Install.WantedBy = ["graphical-session.target"];
      };
    };
  };
}
