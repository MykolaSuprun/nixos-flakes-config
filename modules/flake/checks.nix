# Expose each host's system closure as `checks.<system>.nixos-<host>` so
# `nix flake check` actually builds the configurations (eval-only `nix flake
# check` would not catch package/build breakage). Formatting: formatter.nix.
# NOTE: this makes `nix flake check` heavy (it builds all hosts) — that is
# deliberate; it is the repo's CI gate.
#
# `checks.live-links` renders lib/live-links.nix exactly like real consumers do
# and runs scripts/test-live-links.sh against it (atomic ln -sfn, skip-if-
# unchanged, prefix prune, collision abort, onLink change-gating).
{self, ...}: {
  perSystem = {
    pkgs,
    lib,
    ...
  }: {
    checks =
      lib.mapAttrs' (name: cfg:
        lib.nameValuePair "nixos-${name}" cfg.config.system.build.toplevel)
      self.nixosConfigurations
      // {
        x11-recovery = pkgs.runCommand "hyprland-x11-recovery-check" {nativeBuildInputs = [pkgs.python3];} ''
          cp ${../../scripts/hyprland-x11-recover.py} hyprland-x11-recover.py
          cp ${../../scripts/test-hyprland-x11-recover.py} test-hyprland-x11-recover.py
          python3 -B test-hyprland-x11-recover.py
          touch $out
        '';
        monitor-profile = pkgs.runCommand "monitor-profile-check" {nativeBuildInputs = [pkgs.lua];} ''
          lua ${../../scripts/test-monitor-profile.lua} \
            ${../../dotfiles/hyprland/lua/monitors.lua} \
            ${../../dotfiles/hyprland/lua/workspaces.lua}
          touch $out
        '';
        # Firefox Flow: the engine modules and a generated autoconfig parse,
        # every stylesheet part exists and every --flow-* variable is defined,
        # and the Firefox build still has the chrome the CSS and engine use (a
        # canary for Firefox UI changes, before they reach a desktop).
        firefox-flow = let
          gen = import ../desktop/firefox/_flow.nix {inherit lib;};
          autoconfig = pkgs.writeText "flow-autoconfig.js" (gen.autoconfig {
            engine = "/engine";
            extensions = [
              {
                id = "studio@example";
                path = "/ext";
                version = "1.0.0.42";
                page = "studio.html";
              }
            ];
            prefs = {
              "flow.layout" = "auto";
              "flow.reveal.dwell" = 60;
              "flow.keyGuide" = true;
              "flow.sidebery.extraCss" = ".x { content: \"\\\"\"; }";
              "flow.keys" = builtins.toJSON {flow.panel = "Ctrl+E";};
              "flow.placement" = builtins.toJSON {sidebar-top = ["a@example"];};
              "flow.strip.align" = "start";
            };
          });
          # The Nix layout reaches the engine as {area: [id]}, empty areas dropped.
          placed = gen.placementJson {
            topbarStart = [];
            topbarEnd = ["a@example"];
            sidebarTop = [];
            sidebarBottom = ["b@example"];
            bottom = [];
            menu = [];
          };
          placedWant = ''{"sidebar-bottom":["b@example"],"topbar-end":["a@example"]}'';
          unplaced = gen.placementJson {
            topbarStart = [];
            topbarEnd = [];
            sidebarTop = [];
            sidebarBottom = [];
            bottom = [];
            menu = [];
          };
          palette = pkgs.writeText "flow-palette.css" (gen.palette {
            flavor = "latte";
            accent = "mauve";
          });
          ids = lib.concatStringsSep " " [
            "browser"
            "navigator-toolbox"
            "nav-bar"
            "nav-bar-customization-target"
            "nav-bar-overflow-button"
            "urlbar"
            "urlbar-container"
            "identity-box"
            "identity-icon"
            "identity-icon-label"
            "stop-reload-button"
            "PanelUI-button"
            "PanelUI-menu-button"
            "TabsToolbar"
            "sidebar-box"
            "sidebar"
            "sidebar-header"
            "sidebar-panel-header"
            "sidebar-splitter"
            "sidebar-launcher-splitter"
            "sidebar-container"
            "tabbrowser-tabbox"
            "tabbrowser-tabpanels"
            "mainKeyset"
            # Firefox keys the default keymap moves (keys.firefox).
            "key_search"
            "key_search2"
            "page-action-buttons"
            "userContext-icons"
            "userContext-label"
            "star-button-box"
            "statuspanel-label"
            "fullscr-toggler"
            # Extension buttons move here (FlowPlacement).
            "unified-extensions-area"
            "unified-extensions-button"
            "downloads-button"
          ];
        in
          pkgs.runCommand "firefox-flow-check" {nativeBuildInputs = [pkgs.nodejs-slim pkgs.unzip];} ''
            ${
              if placed == placedWant && unplaced == ""
              then ""
              else throw "firefox-flow check: placementJson gave ${placed} / ${unplaced}"
            }
            engine=${../../dotfiles/firefox/engine}
            flow=${../../dotfiles/firefox/flow}
            for f in $(find "$engine" -name '*.mjs'); do node --check "$f"; done
            node --check ${autoconfig}

            # Stylesheet parts: imported ones exist, every part is imported.
            for part in $(sed -n 's/^@import url("\(.*\)");$/\1/p' "$flow/index.css"); do
              test -f "$flow/$part" || { echo "index.css imports missing $part"; exit 1; }
            done
            for f in "$flow"/[0-9]*.css; do
              grep -q "\"$(basename "$f")\"" "$flow/index.css" || { echo "$(basename "$f") is not imported"; exit 1; }
            done

            # Every --flow-* variable read is declared by the palette, a part
            # or the engine (set on windows, or sent to Sidebery as vars).
            cat ${palette} "$flow"/*.css | grep -o -- '--flow-[a-z0-9-]*:' | tr -d : | sort -u > defined
            grep -oh -- 'setProperty("--flow-[a-z0-9-]*' "$engine"/content/*.mjs | grep -o -- '--flow-[a-z0-9-]*' >> defined
            grep -oh -- '"--flow-[a-z0-9-]*":' "$engine"/content/*.mjs | grep -o -- '--flow-[a-z0-9-]*' >> defined
            grep -oh -- 'var(--flow-[a-z0-9-]*' "$flow"/*.css | sed 's/var(//' | sort -u > used
            missing=$(sort -u defined | comm -13 - used)
            test -z "$missing" || { echo "undefined variables: $missing"; exit 1; }

            # Firefox still has the chrome Flow styles and drives.
            unzip -qo ${pkgs.firefox-unwrapped}/lib/firefox/browser/omni.ja \
              chrome/browser/content/browser/browser.xhtml \
              chrome/browser/content/browser/browser-init.js \
              chrome/browser/content/browser/browser-siteIdentity.js -d omni || true
            c=omni/chrome/browser/content/browser
            for id in ${ids}; do
              grep -q "id=\"$id\"" $c/browser.xhtml || { echo "Firefox no longer has #$id"; exit 1; }
            done
            # The customization API the extension strips are built on.
            unzip -qo ${pkgs.firefox-unwrapped}/lib/firefox/omni.ja \
              'moz-src/browser/components/customizableui/CustomizableUI.sys.mjs' \
              'modules/CustomizableUI.sys.mjs' -d gre 2>/dev/null || true
            cui=$(find gre -name CustomizableUI.sys.mjs 2>/dev/null | head -1 || true)
            test -n "$cui" || { echo "CustomizableUI.sys.mjs moved"; exit 1; }
            for fn in registerArea registerToolbarNode addWidgetToArea getWidget getWidgetIdsInArea getPlacementOfWidget; do
              grep -q "$fn" "$cui" || { echo "CustomizableUI.$fn is gone"; exit 1; }
            done
            grep -q '"browser-window-before-show"' $c/browser-init.js || { echo "browser-window-before-show is gone"; exit 1; }
            for cls in notSecure notSecureText mixedActiveContent weakCipher certErrorPage httpsOnlyErrorPage; do
              grep -q "$cls" $c/browser-siteIdentity.js || { echo "identity class $cls is gone"; exit 1; }
            done
            touch $out
          '';

        live-links = let
          liveLinks = import ../../lib/live-links.nix {inherit lib;};
          instance = liveLinks.mkLiveLinks {
            activationName = "liveLinksCheck";
            nixPath = ../../scripts/live-links-test-fixture;
            # @LL_RUNTIME@ is substituted by the harness with its writable sandbox.
            runtimePath = "@LL_RUNTIME@";
            targetPath = "~/.config/live-links-check";
            filter = name: lib.hasSuffix ".txt" name;
            onLink = "printf 'hook\\n' >> \"$LL_HOOK_LOG\"";
          };
        in
          pkgs.runCommand "live-links-check" {} ''
            printf '%s\n' ${lib.escapeShellArg instance._script} > activation.sh
            cp -r ${../../scripts/live-links-test-fixture} fixture
            bash ${../../scripts/test-live-links.sh} "$PWD/activation.sh" "$PWD/fixture" "$PWD/work"
            touch $out
          '';
      };
  };
}
