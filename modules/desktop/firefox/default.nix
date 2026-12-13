# Firefox with Sidebery and the Flow interface.
#
# Flow (dotfiles/firefox) replaces the tab strip and the static toolbar with
# chrome that stays out of the way: the panel (Sidebery) and the toolbar float
# in from the window edges after a short dwell, Ctrl+E pins the panel, Ctrl+J/K
# switch tabs, and the window width picks Compact, Rail or Docked. Design and decisions:
# ~/Documents/obsidian/general-1/200_projects/firefox-flow/.
#
# Pieces:
#   engine   dotfiles/firefox/engine — a privileged chrome package loaded by
#            the wrapper's autoconfig (mozilla.cfg). Firefox requires signed
#            WebExtensions, so behaviour that a stylesheet cannot express
#            (dwell and grace timers, holds, Ctrl+E, layouts by width) lives
#            here. Changing it needs a rebuild and a Firefox restart.
#   styles   dotfiles/firefox/flow — live-linked into <profile>/chrome/flow;
#            edit and reload from Flow Studio or the browser console
#            (FlowEngine.reloadStyles()), no rebuild.
#   palette  <profile>/chrome/flow-palette.css from catppuccin.flavor/accent.
#   prefs    every option below is a flow.* default pref. Flow Studio
#            (nixconf-private) writes user values on top; resetting a value
#            there brings the Nix value back.
#   keys     one keymap for Flow's actions, Firefox's keys and extension
#            commands (flow.keys); the defaults move every combo Flow takes
#            and every clash between Firefox and the extensions here.
#   extensions  WebExtensions from the store (Flow Studio), installed by the
#            engine as built-in add-ons: unsigned, listed in about:addons.
#
# Sidebery has no API for other add-ons. Flow reaches it through its managed
# storage (the "3rdparty" policy below: managed keys win over the user's
# settings) and a window actor that styles its sidebar page live.
_: {
  flake.modules.homeManager.firefox = {
    config,
    lib,
    pkgs,
    ...
  }: let
    cfg = config.myconf.firefox;
    inherit (cfg) flow;
    gen = import ./_flow.nix {inherit lib;};
    liveLinks = import ../../../lib/live-links.nix {inherit lib;};

    sideberyId = "{3c078156-979c-498b-8990-85f7987dd929}";
    profileDir = "${config.programs.firefox.profilesPath}/${config.programs.firefox.profiles.default.path}";

    engine = builtins.path {
      name = "firefox-flow-engine";
      path = ../../../dotfiles/firefox/engine;
    };

    # Each extension with its version stamped into the manifest (see
    # gen.extensionInfo).
    extensions = map (ext: let
      info = gen.extensionInfo ext.src;
    in
      info
      // {
        page =
          if ext.studio
          then info.page
          else null;
        path = pkgs.runCommand "firefox-flow-ext-${info.version}" {nativeBuildInputs = [pkgs.jq];} ''
          cp -r ${ext.src} $out
          chmod -R u+w $out
          jq --arg v ${info.version} '.version = $v' ${ext.src}/manifest.json > $out/manifest.json
        '';
      })
    flow.extensions;

    flowCfg = pkgs.writeText "firefox-flow.cfg" (gen.autoconfig {
      inherit engine extensions;
      prefs =
        gen.prefsOf flow
        // flow.extraDefaultPrefs
        // {
          # The Sidebery actor imports its module from the engine's store path
          # inside the sandboxed extension process.
          "security.sandbox.content.read_path_whitelist" = "${engine}/";
        };
    });

    amo = slug: "https://addons.mozilla.org/firefox/downloads/latest/${slug}/latest.xpi";

    inherit (lib) mkOption mkEnableOption types;
    enumOpt = values: default: description:
      mkOption {
        type = types.enum values;
        inherit default description;
      };
    intOpt = min: max: default: description:
      mkOption {
        type = types.ints.between min max;
        inherit default description;
      };
    boolOpt = default: description:
      mkOption {
        type = types.bool;
        inherit default description;
      };
    keysOpt = description:
      mkOption {
        type = types.attrsOf types.str;
        default = {};
        inherit description;
      };
  in {
    options.myconf.firefox = {
      enable = mkEnableOption "Firefox with Sidebery";

      flow = {
        enable = boolOpt true "the Flow interface (chrome engine, styles and Sidebery integration)";

        layout = enumOpt ["auto" "compact" "rail" "docked" "focus"] "auto" ''
          Layout. "auto" picks Compact, Rail or Docked by window width
          (see autoLayout); "focus" shows chrome only from the keyboard.
        '';
        density = enumOpt ["dense" "cosy" "roomy"] "cosy" "Row and toolbar size.";
        material = enumOpt ["solid" "tonal" "glass"] "solid" ''
          Surfaces. "tonal" tints them with the accent; "glass" makes the
          toolbar and command bar translucent (the panel stays near opaque).
        '';
        motion = enumOpt ["normal" "reduced" "off"] "normal" ''
          "reduced" fades instead of sliding; the system's reduced-motion
          setting also turns "normal" into "reduced".
        '';

        sidebarWidth = intOpt 200 520 280 "Panel width in pixels.";
        railWidth = intOpt 40 72 48 "Rail width in pixels (the favicon column).";
        autoLayout = {
          railAt = intOpt 480 4000 960 "Window width from which auto uses Rail.";
          dockedAt = intOpt 480 6000 1440 "Window width from which auto uses Docked.";
        };

        reveal = {
          dwellMs = intOpt 0 1000 60 "Rest time at the window edge before the chrome comes out.";
          graceMs = intOpt 0 3000 250 "Delay before the panel hides after the pointer leaves.";
          toolbarGraceMs = intOpt 0 3000 350 "Delay before the toolbar hides after the pointer leaves.";
          edgePx = intOpt 2 24 6 "Width of the window-edge zones.";
          onExit = boolOpt true ''
            Leaving the window through its top edge (or left edge in Compact)
            shows the toolbar (panel) at once, so an overshoot is not lost.
          '';
          toolbarWithPanel = boolOpt false "Bring the toolbar out together with the panel.";
        };

        peek = {
          key = enumOpt ["ctrl" "alt" "off"] "ctrl" ''
            Holding this modifier alone, with the pointer still, shows the
            chrome and the key guide. Any other key, a click or moving the
            pointer cancels it, so Ctrl+click and shortcuts are unaffected.
          '';
          delayMs = intOpt 150 1500 450 "How long the peek key must be held.";
        };

        commandBar = enumOpt ["center" "toolbar"] "center" ''
          Where the address field opens on Ctrl+L: a centred command bar, or
          in place in the toolbar.
        '';
        keyGuide = boolOpt true "Show the key guide while peeking.";
        flashOnTabSwitch = boolOpt true "Show the panel briefly when Ctrl+J/K switch tabs (Compact, Focus).";
        # Where extension buttons go, by add-on id in display order. An
        # extension that is not listed keeps its place. Flow Studio edits the
        # same map (Extensions page).
        placement = let
          places = {
            topbarStart = "Top bar, just before the address field.";
            topbarEnd = "Top bar, just after the address field.";
            sidebarTop = "A strip above Sidebery, inside the panel.";
            sidebarBottom = "A strip below Sidebery, inside the panel.";
            bottom = "A floating dock at the bottom edge, revealed like the toolbar.";
            menu = "Firefox's extensions menu (where an extension goes by default).";
          };
        in
          lib.mapAttrs (_: description:
            mkOption {
              type = types.listOf types.str;
              default = [];
              inherit description;
            })
          places;
        strips = {
          align = enumOpt ["start" "center" "end" "spread"] "start" "How the buttons sit in a strip.";
          rest = enumOpt ["fit" "hidden"] "fit" ''
            The resting Rail is only as wide as its column: "fit" shows the
            buttons that fit, "hidden" folds the panel's strips away until the
            panel opens.
          '';
          separator = boolOpt true "A hairline between a panel strip and the tabs.";
          dock = enumOpt ["reveal" "always"] "reveal" ''
            The bottom dock: "reveal" shows it when the pointer rests at the
            bottom edge (or the peek key is held); "always" keeps it shown.
          '';
        };
        trimToolbar = boolOpt true "Trim the toolbar once to navigation, address, downloads and extensions.";
        debug = boolOpt false "Log reveal state changes to the browser console.";

        sidebery = {
          inject = boolOpt true "Style Sidebery's sidebar with the Flow palette, density and material.";
          containerMark = enumOpt ["off" "dot" "bar"] "off" "How a tab shows its container: a dot on the favicon, a bar, or not at all.";
          treeGuides = boolOpt false "Draw guide lines for nested tabs.";
          treeIndent = intOpt 0 32 12 "Indent per tree level in pixels.";
          closeButton = enumOpt ["hover" "always" "never"] "hover" "When tab rows show their close button.";
          pinned = enumOpt ["list" "grid" "sidebery"] "list" ''
            Pinned tabs as rows (they line up with the rail) or as a grid of
            icons; written to Sidebery's settings. "sidebery" leaves it to
            Sidebery.
          '';
          extraCss = mkOption {
            type = types.lines;
            default = "";
            description = "CSS appended after Flow's Sidebery styles.";
          };
          managedSettings = mkOption {
            type = types.attrsOf (types.oneOf [types.bool types.int types.str]);
            default = {};
            description = ''
              Sidebery settings forced through its managed storage. They win
              over Sidebery's own settings page and over Flow Studio, so keep
              this to what Flow depends on.
            '';
          };
        };

        keys = {
          flow = keysOpt ''
            Flow's actions: panel, nextTab, prevTab, keyGuide, studio.
            Shortcuts use the WebExtension notation ("Ctrl+Shift+K",
            "Ctrl+Comma"); "" unbinds.
          '';
          firefox = keysOpt ''
            Firefox's own keys by <key> id (browser.xhtml), rebound or
            disabled with "".
          '';
          extensions = mkOption {
            type = types.attrsOf (types.attrsOf types.str);
            default = {};
            description = ''
              Extension commands by add-on id and command name. A command
              dropped from here goes back to the extension's default.
            '';
          };
        };

        extensions = mkOption {
          type = types.listOf (types.submodule {
            options = {
              src = mkOption {
                type = types.path;
                description = "WebExtension directory (manifest.json with a gecko id).";
              };
              studio = boolOpt false "Its options page is Flow Studio (the studio key opens it).";
            };
          });
          default = [];
          description = ''
            WebExtensions installed as built-in add-ons: no signature needed,
            listed in about:addons, allowed to use Flow's privileged API.
          '';
        };

        extraDefaultPrefs = mkOption {
          type = types.attrsOf (types.oneOf [types.bool types.int types.str]);
          default = {};
          description = "More default prefs for the autoconfig fragment (add-on settings).";
        };
      };
    };

    config = lib.mkIf cfg.enable (lib.mkMerge [
      {
        programs.firefox = {
          enable = true;
          configPath = ".mozilla/firefox"; # existing profile location (pre-26.05 default)
          policies.ExtensionSettings = {
            ${sideberyId} = {
              install_url = amo "sidebery";
              installation_mode = "force_installed";
              private_browsing = true;
            };
            "uBlock0@raymondhill.net" = {
              install_url = amo "ublock-origin";
              installation_mode = "normal_installed";
            };
            "search@kagi.com" = {
              install_url = amo "kagi-search-for-firefox";
              installation_mode = "normal_installed";
            };
            # Kagi Translate
            "{bd6be57d-91d7-41d2-b61d-3ba20f7942e5}" = {
              install_url = amo "kagi-translate";
              installation_mode = "normal_installed";
            };
            "tab-stash@condordes.net" = {
              install_url = amo "tab-stash";
              installation_mode = "normal_installed";
            };
            "vpn@proton.ch" = {
              install_url = amo "proton-vpn-firefox-extension";
              installation_mode = "normal_installed";
            };
            # Proton Pass
            "78272b6fa58f4a1abaac99321d503a20@proton.me" = {
              install_url = amo "proton-pass";
              installation_mode = "normal_installed";
            };
            # Privacy Badger
            "jid1-MnnxcxisBPnSXQ@jetpack" = {
              install_url = amo "privacy-badger17";
              installation_mode = "normal_installed";
            };
          };
          profiles.default = {
            isDefault = true;
            settings = {
              "svg.context-properties.content.enabled" = true;
              # Use the XDG desktop portal's file picker (Dolphin via
              # xdg-desktop-portal-kde, see nixos/xdg.nix) instead of Firefox's
              # bundled GTK dialog. Value must be a number, not a string.
              "widget.use-xdg-desktop-portal.file-picker" = 1;
              "widget.use-xdg-desktop-portal" = true;
            };
            extensions.force = true;
          };
        };
      }

      (lib.mkIf flow.enable (lib.mkMerge [
        {
          # Only what Flow depends on: plain theme under the Flow variables,
          # native context menus (they hold the panel open while shown) and
          # thin overlay scrollbars.
          myconf.firefox.flow.sidebery.managedSettings = lib.mapAttrs (_: lib.mkDefault) {
            theme = "plain";
            ctxMenuNative = true;
            nativeScrollbars = true;
            nativeScrollbarsThin = true;
          };

          # Ctrl is Flow's modifier: Ctrl+E panel, Ctrl+J/K tabs, Ctrl+/ keys,
          # Ctrl+, Studio. What those took, and every clash between Firefox
          # and the installed extensions, moves here. Per binding, so a host
          # can override one without restating the rest.
          myconf.firefox.flow.keys = {
            flow = lib.mapAttrs (_: lib.mkDefault) {
              panel = "Ctrl+E";
              nextTab = "Ctrl+J";
              prevTab = "Ctrl+K";
              keyGuide = "Ctrl+Slash";
              studio = "Ctrl+Comma";
            };
            # Web search was Ctrl+K and Ctrl+J.
            firefox = lib.mapAttrs (_: lib.mkDefault) {
              key_search = "Ctrl+Alt+K";
              key_search2 = "";
            };
            extensions = lib.mapAttrs (_: lib.mapAttrs (_: lib.mkDefault)) {
              # Ctrl+E is the panel key; Alt+Space belongs to Hyprland.
              ${sideberyId} = {
                _execute_sidebar_action = "";
                up = "Alt+Up";
                down = "Alt+Down";
                activate = "Alt+Enter";
              };
              # Kagi Translate: Alt+D is Firefox's "focus the address field".
              "{bd6be57d-91d7-41d2-b61d-3ba20f7942e5}".define_selection = "Ctrl+Alt+D";
              # Proton Pass: Ctrl+Shift+Y is Firefox's Downloads.
              "78272b6fa58f4a1abaac99321d503a20@proton.me"._execute_action = "Ctrl+Alt+Y";
            };
          };

          programs.firefox = {
            package = pkgs.firefox.override {extraPrefsFiles = ["${flowCfg}"];};
            policies."3rdparty".Extensions.${sideberyId}.settings = flow.sidebery.managedSettings;
            profiles.default.settings = {
              # The revamped sidebar without its launcher; Flow places it.
              "sidebar.revamp" = true;
              "sidebar.verticalTabs" = false;
              "sidebar.visibility" = "hide-launcher";
              "sidebar.position_start" = true;
              "sidebar.animation.enabled" = false;
              "browser.toolbars.bookmarks.visibility" = "never";
              # A lone Alt does not focus the hidden menu bar (Alt can be
              # the peek key).
              "ui.key.menuAccessKeyFocuses" = false;
              "widget.gtk.overlay-scrollbars.enabled" = true;
            };
          };

          home.file."${profileDir}/chrome/flow-palette.css".text = gen.palette {
            inherit (config.catppuccin) flavor accent;
          };
        }

        # The stylesheet parts live in the checkout so edits apply on reload.
        {
          home.activation =
            (liveLinks.mkLiveLinks {
              activationName = "linkFirefoxFlow";
              nixPath = ../../../dotfiles/firefox/flow;
              runtimePath = "${config.home.sessionVariables.NIXOS_CONF_DIR}/dotfiles/firefox/flow";
              targetPath = "~/${profileDir}/chrome/flow";
              filter = name: lib.hasSuffix ".css" name;
            }).home.activation;
        }
      ]))
    ]);
  };
}
