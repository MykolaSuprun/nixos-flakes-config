_: {
  flake.modules.homeManager.ovis = {
    config,
    lib,
    pkgs,
    ...
  }: {
    options.myconf.ovis.enable = lib.mkEnableOption "Ovis herdr-core terminal and web client";

    config = lib.mkIf config.myconf.ovis.enable {
      home.packages = [pkgs.nixconf.ovis];
    };
  };
}
