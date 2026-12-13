# Home Manager configuration for mykolas on geks-zenbook (Intel laptop).
# Shared user settings: modules/users/mykolas.nix.
{inputs, ...}: {
  configurations.nixos.geks-zenbook.home = {
    pkgs,
    lib,
    ...
  }: {
    myconf = {
      shell.enable = true;
      ssh.enable = true;
      dev.enable = true;
      dev.gui.enable = true;
      dev.gpu = "intel";
      git.enable = true;
      nix-index.enable = true;
      desktop.enable = true;
      firefox.enable = true; # Firefox + Sidebery with the Flow interface
      flowStudio.enable = true; # Flow profiles and tuning (nixconf-private)
      chromium.enable = true;
      catppuccin.enable = true;
      catppuccin.flavor = lib.mkDefault "mocha";
      ghostty.enable = true;
      wezterm.enable = true;
      rofi.enable = true;
      fcitx5.enable = true;
      opencode.enable = true;
      herdr.enable = true;
      hcv.enable = true;
    };

    services.ai-gateway.enable = true;
    programs.aidev.enable = true;

    programs.noctalia.enable = true; # v5 Noctalia shell (built-in default settings)

    # herdr plugins — declarative via nix-herdr-manager (programs.herdr-hpm),
    # same setup as geks-nixos (see modules/hosts/geks-nixos/home.nix).
    programs.herdr-hpm = {
      enable = true;
      manifestChecks = ["${inputs.herdr-vimnav}/herdr-plugin.toml"];
      plugins = [
        inputs.herdr-vimnav.packages.${pkgs.stdenv.hostPlatform.system}.default
      ];
    };

    hyprconf = {
      monitorProfile = {
        schemaVersion = 1;
        primary = {
          label = "Samsung OLED";
          selector = "desc:Samsung Display Corp. 0x4190";
          mode = "2880x1800@120";
          position = "0x0";
          scale = 1.5;
          bitdepth = 10;
        };
        secondary = {
          label = "BOE secondary panel";
          selector = "desc:BOE 0x0A8D";
          mode = "2880x864@120";
          position = "0x1200";
          scale = 1.5;
          bitdepth = 10;
          hyprland = {
            cm = "hdr";
            sdrbrightness = 1.4;
            sdrsaturation = 1.0;
          };
          devices = [{name = "ILTouch0001:00 222A:0001";}];
        };
      };
      noctalia.enable = true;
      hyprland.enable = true;
      hypridle.oledOptimized = true;
    };

    home.stateVersion = "25.05";
  };
}
