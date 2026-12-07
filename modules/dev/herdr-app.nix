_: {
  flake.modules.homeManager.herdr-app = {
    config,
    lib,
    pkgs,
    ...
  }: let
    liveLinks = import ../../lib/live-links.nix {inherit lib;};
    source = "${config.home.sessionVariables.NIXOS_CONF_DIR}/dotfiles/herdr-app";
    target = "${config.xdg.configHome}/herdr-app";
  in {
    options.myconf.herdrApp.enable = lib.mkEnableOption "Herdr desktop configuration";

    config = lib.mkIf config.myconf.herdrApp.enable {
      # The app owns its runtime state and may atomically rewrite keys/settings.
      # Link only our mod and themes, then merge managed keys into its own files.
      home.activation = lib.mkMerge [
        (liveLinks.mkLiveLinks {
          activationName = "linkHerdrAppThemes";
          nixPath = ../../dotfiles/herdr-app/themes;
          runtimePath = "${source}/themes";
          targetPath = "${target}/themes";
          filter = name: lib.hasSuffix ".json" name;
        }).home.activation
        (liveLinks.mkLiveLinks {
          activationName = "linkHerdrAppPrefix";
          nixPath = ../../dotfiles/herdr-app/mods/nixconf-prefix;
          runtimePath = "${source}/mods/nixconf-prefix";
          targetPath = "${target}/mods/nixconf-prefix";
          filter = name: lib.elem name ["main.js" "mod.json"];
        }).home.activation
        {
          mergeHerdrAppConfig = lib.hm.dag.entryAfter ["linkHerdrAppThemes" "linkHerdrAppPrefix"] ''
            run ${pkgs.coreutils}/bin/env PATH=${lib.makeBinPath [pkgs.coreutils pkgs.diffutils pkgs.jq]}:$PATH \
              ${pkgs.bash}/bin/bash ${../../scripts/merge-herdr-app-config.sh} \
              ${lib.escapeShellArg target} ${../../dotfiles/herdr-app}
          '';
        }
      ];
    };
  };
}
