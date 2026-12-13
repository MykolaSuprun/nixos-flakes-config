{inputs, ...}: {
  flake.modules.homeManager.desktop = {
    pkgs,
    lib,
    config,
    ...
  }: {
    imports = [inputs.zen-browser.homeModules.beta];
    options.myconf.desktop.enable = lib.mkEnableOption "desktop apps";
    config = lib.mkIf config.myconf.desktop.enable {
      home.sessionVariables = let
        # Wrapped HM package's real binary (`zen-beta`; the package ships no
        # `zen`), so $BROWSER tracks the package and can't dangle.
        zen = lib.getExe config.programs.zen-browser.finalPackage;
      in {
        NIXOS_OZONE_WL = "1";
        APP2UNIT_SLICES = "a=app-graphical.slice b=background-graphical.slice s=session-graphical.slice";
        BEMENU_BACKEND = "wayland";
        BROWSER = zen;
        DEFAULT_BROWSER = zen;
      };

      xdg.configFile = {
        # KWallet defaults — pre-seeded so the first-ever kwalletd6 prompt (after
        # enabling the secrets module) defaults to a blowfish "kdewallet" using the
        # login password, which pam_kwallet_init then auto-unlocks. apiEnabled
        # opts kwalletd6 into serving org.freedesktop.secrets on Hyprland.
        kwalletrc.text = ''
          [Wallet]
          Enabled=true
          Default Wallet=kdewallet
          First Use=false
          Close When Idle=false

          [org.freedesktop.secrets]
          apiEnabled=true
        '';
      };

      # Watches the clipboard (text + images) into cliphist's database; bound to
      # the UWSM Hyprland target like the other session services.
      services.cliphist = {
        enable = true;
        systemdTargets = ["wayland-session@hyprland.desktop.target"];
      };

      # Home Manager's generic watcher overlaps its dedicated image watcher.
      systemd.user.services.cliphist.Service.ExecStart = let
        cfg = config.services.cliphist;
      in
        lib.mkForce "${lib.getExe' cfg.clipboardPackage "wl-paste"} --type text --watch ${lib.getExe cfg.package} ${lib.escapeShellArgs cfg.extraOptions} store";

      programs = {
        zen-browser = {
          enable = true;
          # Mirror Firefox's portal picker setting (zen-browser HM module is
          # built on mkFirefoxModule, so the schema is identical). Zen is the
          # DEFAULT_BROWSER on these hosts, so this matters more than the
          # Firefox aspect (modules/desktop/firefox) for day-to-day use.
          profiles.default.settings = {
            "widget.use-xdg-desktop-portal.file-picker" = 1;
            "widget.use-xdg-desktop-portal" = true;
          };
        };
      };

      home.packages = with pkgs; [
        # plasma packages and basic applications
        # kdePackages.sddm-kcm
        kdePackages.ark
        kdePackages.yakuake
        kdePackages.dolphin
        kdePackages.kservice
        kdePackages.qtstyleplugin-kvantum
        krusader
        #krusader dependencies
        xxdiff
        kdiff3
        krename
        kdePackages.okular
        kdePackages.gwenview
        kdePackages.kde-cli-tools
        kdePackages.kio-extras
        pkgs.stable.zoom-us

        nemo-with-extensions

        ddcutil # monitor management

        (writeShellApplication {
          name = "cliphist-pick";
          runtimeInputs =
            if config.myconf.qs-flow.enable
            then [config.programs.qs-flow.package]
            else [cliphist rofi wl-clipboard];
          text =
            if config.myconf.qs-flow.enable
            then ''
              exec qs-flow-open clipboard
            ''
            else ''
              cliphist list | rofi -dmenu -p "Clipboard" | cliphist decode | wl-copy
            '';
        })
        pkgs.kdePackages.qttools
        krita-unwrapped

        # icon themes
        catppuccin-papirus-folders

        # internet
        proton-vpn
        proton-pass
        protonmail-desktop
        proton-authenticator-bin
        lbry
        vivaldi
        filen-desktop
        impala # tui wifi manager
        ladybird

        # social
        discord
        signal-desktop
        ayugram-desktop
        telegram-desktop

        # other
        bluetui
        pkgs.nixconf.bt-profile-switch # bluetooth device profile switcher (A2DP <-> HFP)
        pkgs.stable.megasync
        cryptomator
        qbittorrent
        protonup-qt
        protonplus
        protonup-ng
        ldacbt
        spotify-player
        ffmpeg-full

        obsidian
        basalt
        onlyoffice-desktopeditors

        # virtualization
        distrobox
        docker-compose

        # wine, steam and other gaming related packages
        # bottles
        mangohud

        # media
        spotify
        vlc
        cider-2
        yt-dlp

        # gaming
        pkgs.stable.limo
        umu-launcher
        # steamtinkerlaunch dependencies
        xdotool
        xwininfo
        yad
        unzip
        unixtools.xxd
        bemenu
        pkgs.freerdp
        pkgs.stable.gtk-frdp
        evtest
      ];
    };
  };
}
