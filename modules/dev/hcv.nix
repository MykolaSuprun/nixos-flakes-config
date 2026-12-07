{inputs, ...}: {
  flake.modules.homeManager.hcv = {
    config,
    lib,
    ...
  }: {
    imports = [inputs.hcv.homeManagerModules.default];

    options.myconf.hcv.enable = lib.mkEnableOption "hcv, the Herdr Core terminal client";

    config = lib.mkIf config.myconf.hcv.enable {
      programs.hcv = {
        enable = true;
        appearance = {
          preset = "studio-deck";
          color_preset = "latte-ink";
        };
        settings.tty = {
          mode = "auto";
          colors = "ansi";
          glyphs = "ascii";
        };
      };
    };
  };
}
