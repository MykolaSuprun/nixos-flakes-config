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
          # Firefox block below for day-to-day use.
          profiles.default.settings = {
            "widget.use-xdg-desktop-portal.file-picker" = 1;
            "widget.use-xdg-desktop-portal" = true;
          };
        };
        firefox = {
          enable = true;
          configPath = ".mozilla/firefox"; # existing profile location (pre-26.05 default)
          policies = {
            ExtensionSettings = {
              # Sidebery's official Extension ID
              "{3c078156-979c-498b-8990-85f7987dd929}" = {
                install_url = "https://addons.mozilla.org/firefox/downloads/latest/sidebery/latest.xpi";
                installation_mode = "force_installed";
                private_browsing = true;
              };
              # uBlock Origin
              "uBlock0@raymondhill.net" = {
                install_url = "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi";
                installation_mode = "normal_installed";
              };
              # Kagi search
              "search@kagi.com" = {
                install_url = "https://addons.mozilla.org/firefox/downloads/latest/kagi-search-for-firefox/latest.xpi";
                installation_mode = "normal_installed";
              };
              # Kagi search
              "{bd6be57d-91d7-41d2-b61d-3ba20f7942e5}" = {
                install_url = "https://addons.mozilla.org/firefox/downloads/latest/kagi-translate/latest.xpi";
                installation_mode = "normal_installed";
              };
              # Tab Stash
              "tab-stash@condordes.net" = {
                install_url = "https://addons.mozilla.org/firefox/downloads/latest/tab-stash/latest.xpi";
                installation_mode = "normal_installed";
              };
              # Proton VPN
              "vpn@proton.ch" = {
                install_url = "https://addons.mozilla.org/firefox/downloads/latest/proton-vpn-firefox-extension/latest.xpi";
                installation_mode = "normal_installed";
              };
              # Proton Pass
              "78272b6fa58f4a1abaac99321d503a20@proton.me" = {
                install_url = "https://addons.mozilla.org/firefox/downloads/latest/proton-pass/latest.xpi";
                installation_mode = "normal_installed";
              };
              # Privacy Badger
              "jid1-MnnxcxisBPnSXQ@jetpack" = {
                install_url = "https://addons.mozilla.org/firefox/downloads/latest/privacy-badger17/latest.xpi";
                installation_mode = "normal_installed";
              };
            };
          };
          profiles.default = {
            isDefault = true;

            # 1. Flip the required about:config flags declaratively
            settings = {
              "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
              # Optional: Often needed for custom UI svgs/themes to render correctly in userChrome
              "svg.context-properties.content.enabled" = true;
              # Use the XDG desktop portal's file picker (Dolphin via
              # xdg-desktop-portal-kde, see nixos/xdg.nix) instead of Firefox's
              # bundled GTK dialog. Value must be a number, not a string.
              "widget.use-xdg-desktop-portal.file-picker" = 1;
              "widget.use-xdg-desktop-portal" = true;
            };
            extensions = {
              force = true;
            };

            # 2. Inject the auto-hide CSS directly
            userChrome =
              # css
              ''
                /* Hide the native top tab bar */
                #TabsToolbar {
                    visibility: collapse !important;
                }

                /* Remove the Sidebery interface header entirely */
                    #sidebar-box #sidebar-header {
                    display: none !important;
                }

                /* 1. Base container — collapsed to a hairline; only the trigger
                   zone below is interactive. */
                #sidebar-box {
                  position: relative !important;
                  min-width: 0px !important;
                  max-width: 0px !important;
                  z-index: 100 !important;
                  overflow: visible !important;
                }

                /* 2. Invisible trigger zone — 6px strip flush with the screen
                   edge, full height. The cursor must dwell right at the edge,
                   so a grazing motion passes through without firing. */
                #sidebar-box::after {
                  content: "" !important;
                  position: absolute !important;
                  top: 0 !important;
                  left: 0 !important;
                  width: 6px !important;
                  height: 100% !important;
                  z-index: 99 !important;
                }

                /* 3. The sidebar — off-canvas by default. Retract path uses a
                    0.3s grace delay + 0.2s fade-out, totalling ~0.5s between
                    cursor-exit and fully hidden. */
                #sidebar {
                  position: absolute !important;
                  left: 0px !important;
                  width: 260px !important;
                  height: 100vh !important;
                  margin-left: -260px !important;
                  opacity: 0.85 !important;
                  transition:
                    margin-left 0.2s cubic-bezier(0.22, 1, 0.36, 1) 0.3s,
                    opacity 0.2s cubic-bezier(0.22, 1, 0.36, 1) 0.3s !important;
                  z-index: 101 !important; /* Above the trigger buffer */
                  background: var(--lwt-accent-color) !important;
                }

                /* 4. Reveal on hover / drag-over — instant trigger (0s delay)
                    with a very quick 0.1s expand animation. */
                #sidebar-box:hover #sidebar,
                #sidebar-box:-moz-drag-over #sidebar {
                  margin-left: 0px !important;
                  opacity: 1 !important;
                  transition:
                    margin-left 0.1s cubic-bezier(0.22, 1, 0.36, 1) 0s,
                    opacity 0.1s cubic-bezier(0.22, 1, 0.36, 1) 0s !important;
                }
              '';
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
