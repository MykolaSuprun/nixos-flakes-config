# Home Manager configuration for mykolas on geks-nixos (AMD desktop).
# Shared user settings: modules/users/mykolas.nix.
{inputs, ...}: {
  configurations.nixos.geks-nixos.home = {
    config,
    osConfig,
    pkgs,
    lib,
    ...
  }: let
    gamingDisplay = config.hyprconf.monitorProfile.primary;
    gamingMonitor = gamingDisplay.selector;
    gamingResolution = lib.head (lib.splitString "@" gamingDisplay.inputs.${gamingDisplay.defaultInput}.mode);
    gamingGpuId = "1002:744c"; # RX 7900 XTX
    gamingGpuEnv = ''
      export DRI_PRIME=${lib.escapeShellArg gamingGpuId}
      export MESA_VK_DEVICE_SELECT=${lib.escapeShellArg "${gamingGpuId}!"}
    '';
    speechRuntime = inputs.ai-gateway.packages.${pkgs.stdenv.hostPlatform.system}.audiocpp-ming;
    discreteSpeechRuntime = pkgs.symlinkJoin {
      name = "ai-gateway-speech-dgpu";
      paths = [speechRuntime];
      nativeBuildInputs = [pkgs.makeWrapper];
      postBuild = ''
        wrapProgram "$out/bin/audiocpp_server" \
          --set DRI_PRIME ${lib.escapeShellArg "${osConfig.environment.sessionVariables.DGPU_ADDR}!"}
      '';
    };
    steam = lib.getExe osConfig.programs.steam.package;
    steam-dgpu = pkgs.writeShellScript "steam-dgpu" ''
      ${gamingGpuEnv}
      exec ${steam} "$@"
    '';
    steam-gamescope = pkgs.writeShellApplication {
      name = "steam-gamescope";
      runtimeInputs = [osConfig.programs.hyprland.package pkgs.jq config.programs.qs-flow.package];
      text = ''
        ${gamingGpuEnv}

        display_mode() {
          hyprctl -j monitors | jq -r \
            --arg primary ${lib.escapeShellArg (lib.removePrefix "desc:" gamingMonitor)} \
            --arg native ${lib.escapeShellArg gamingResolution} '
              def is_primary: (.description // "") | startswith($primary);
              def highest($size):
                ($size + "@") as $prefix
                | [.availableModes[]? | select(startswith($prefix))
                   | ltrimstr($prefix) | rtrimstr("Hz") | tonumber?]
                | max | select(. > 0) | {size: $size, rate: .};

              (first(.[] | select(is_primary)) // first(.[] | select(.focused))) // empty
              | select(.width > 0 and .height > 0 and .refreshRate > 0)
              | "\(.width)x\(.height)" as $current_size
              | ((if is_primary then highest($native) else empty end) // highest($current_size) // null) as $best
              | [.name, .width, .height, (.refreshRate | round),
                 (if $best != null and ($best.size != $current_size or $best.rate > .refreshRate + 0.01)
                  then "\($best.size)@\($best.rate)" else "-" end)] | @tsv
            '
        }

        mode_args=()
        if mode_info=$(display_mode) && [[ -n "$mode_info" ]]; then
          IFS=$'\t' read -r output width height refresh preferred_mode <<< "$mode_info"
          if [[ "$preferred_mode" != - ]]; then
            # Use the display controller so it retains the mode across reconciliation.
            if ! IFS=$'\t' read -r display_id digest < <(
              qs-flow-displays status | jq -r --arg output "$output" '
                select(.configuration.valid) | .configuration.digest as $digest
                | first(.monitors[] | select(.connector == $output and .observedEnabled))
                | [.id, $digest] | @tsv
              '
            ) || ! qs-flow-displays configure "$display_id" --expected-config "$digest" \
              --json "$(jq -cn --arg mode "$preferred_mode" '{mode: $mode}')" >/dev/null; then
              printf 'Could not set %s to %s. Using the active display mode.\n' "$output" "$preferred_mode" >&2
            fi

            # Gamescope follows the physical output. Seed it with the confirmed mode.
            if mode_info=$(display_mode) && [[ -n "$mode_info" ]]; then
              IFS=$'\t' read -r _ width height refresh _ <<< "$mode_info"
            fi
          fi
          mode_args=(
            --output-width "$width" --output-height "$height"
            --nested-width "$width" --nested-height "$height" --nested-refresh "$refresh"
          )
        fi

        # Prefer XWayland for SDL games, where Gamescope's Vulkan layer exposes HDR.
        # Launching MangoApp here causes a respawn loop with --expose-wayland.
        # Select the desktop UI even when Steam would restore Big Picture.
        exec ${lib.getExe osConfig.programs.gamescope.package} \
          --backend wayland --fullscreen --adaptive-sync --hdr-enabled --expose-wayland \
          --prefer-vk-device ${lib.escapeShellArg gamingGpuId} "''${mode_args[@]}" -- \
          ${lib.getExe' pkgs.coreutils "env"} ENABLE_GAMESCOPE_WSI=1 DXVK_HDR=1 SDL_VIDEODRIVER=x11 \
          ${steam} -nobigpicture "$@"
      '';
    };
  in {
    myconf = {
      shell.enable = true;
      ssh.enable = true;
      dev.enable = true;
      dev.gui.enable = true;
      dev.gpu = "amd";
      git.enable = true;
      nix-index.enable = true;
      desktop.enable = true;
      firefox.enable = true; # Firefox + Sidebery with the Flow interface
      flowStudio.enable = true; # Flow profiles and tuning (nixconf-private)
      chromium.enable = true;
      qs-flow.enable = true; # vendored-minflair quickshell shell; owns the lock
      catppuccin.enable = true;
      catppuccin.flavor = lib.mkDefault "latte";
      ghostty.enable = true;
      wezterm.enable = true;
      rofi.enable = true;
      fcitx5.enable = true;
      opencode.enable = true;
      openpets.enable = true;
      liveAgents = {
        enable = true;
        qsFlow.enable = true;
        openclaw = {
          enable = true;
          workspace = "10";
        };
      };
      openclaw.enable = true;
      chatgpt.enable = true;
      # Strata — local LLM inference engine. The backend matches this host's
      # card (Radeon RX 7900 XT/XTX, gfx1100); the engine is pre-seeded into
      # the components folder so the Terminal can start it.
      strata.enable = true;
      strata.backend = "hip-rx7900";
      strata.clients.enable = true; # OpenCode, Pi and Claude desktop-model connections
      herdr.enable = true;
      hcv.enable = true;
      herdrApp.enable = true;
      ovis.enable = true;
    };

    services.ai-gateway = {
      enable = true;
      sandboxPort = 0;
      localInference = {
        modelRoot = "${config.home.homeDirectory}/.lmstudio/models";
        package = pkgs.llama-cpp-rocm;
        gpuAccess = true;
        audioCppPackage = discreteSpeechRuntime;
        # Vulkan exposes the selected PCI device to audio.cpp as Vulkan0.
        audioCppGpuDevices = ["Vulkan0"];
      };
    };
    programs.aidev.enable = true;

    # Keep OpenPets available for manual launch without starting it at login or resume.
    systemd.user.services = {
      openpets.Install.WantedBy = lib.mkForce [];
      openpets-resume-recovery.Install.WantedBy = lib.mkForce [];
    };

    # Noctalia shell off (qs-flow replaces it); the input + greeter stay for
    # rollback, and noctalia-greeter still owns the login screen.
    programs.noctalia.enable = false;

    # herdr plugins — declarative via nix-herdr-manager (programs.herdr-hpm):
    # the plugin store paths are linked into herdr's registry at HM activation
    # and undeclared store links are pruned. The bare package entry works because
    # the plugin flake ships passthru.herdrPluginId.
    programs.herdr-hpm = {
      enable = true;
      # Version guard: the plugin manifest declares min_herdr_version; the module
      # asserts it against programs.herdr.package.version at EVAL time. Read from
      # the flake INPUT SOURCE tree (already realized during resolution — not
      # IFD; a store path built from the package would be).
      manifestChecks = ["${inputs.herdr-vimnav}/herdr-plugin.toml"];
      plugins = let
        inherit (pkgs.stdenv.hostPlatform) system;
      in [
        inputs.herdr-vimnav.packages.${system}.default
        inputs.nix-herdr-manager.packages.${system}.herdr-simple-switcher
        inputs.nix-herdr-manager.packages.${system}.herdr-configurable-picker
      ];
    };

    hyprconf = {
      monitorProfile = {
        schemaVersion = 1;
        primary = {
          label = "ASUS VG34V";
          selector = "desc:ASUSTek COMPUTER INC ASUS VG34V";
          defaultInput = "dp-1";
          ddc = {
            model = "ASUS VG34V";
            mfg = "AUS";
          };
          inputs = {
            "dp-1" = {
              connector = "DP-1";
              connectorType = "DP";
              mode = "3440x1440@165";
              position = "0x0";
              scale = 1;
              bitdepth = 10;
            };
            "hdmi-1" = {
              connector = "HDMI-A-2";
              connectorType = "HDMI-A";
              mode = "3440x1440@99.98";
              position = "0x0";
              scale = 1;
              bitdepth = 8;
            };
          };
        };
        secondary = {
          label = "ARZOPA";
          selector = "desc:GWD ARZOPA 0x48310206";
          connector = "DP-5";
          mode = "2560x1600@60";
          position = "704x1440";
          scale = 1.6;
          bitdepth = 10;
        };
      };
      noctalia.enable = false;
      hyprland = {
        enable = true;
        # Mixed-scale AMD outputs exhibit stale hardware cursor shapes.
        softwareCursor = true;
      };
    };

    home.sessionVariables.STEAM_EXTRA_COMPAT_TOOLS_PATHS = "$HOME/.steam/root/compatibilitytools.d";
    home.stateVersion = "24.11";

    wayland.windowManager.hyprland.extraConfig = lib.mkAfter ''
      hl.window_rule({
        match = { class = "^gamescope$" },
        monitor = ${lib.generators.toLua {} gamingMonitor},
        fullscreen = true,
        immediate = false,
      })
    '';

    xdg = {
      desktopEntries.steam = {
        name = "Steam";
        genericName = "Game Store";
        comment = "Launch Steam in fullscreen Gamescope";
        exec = "${lib.getExe osConfig.programs.uwsm.package} app -s a -- ${lib.getExe steam-gamescope} %U";
        icon = "steam";
        categories = ["Game"];
        mimeType = ["x-scheme-handler/steam" "x-scheme-handler/steamlink"];
        type = "Application";
        terminal = false;
        actions.normal = {
          name = "Launch without Gamescope";
          exec = "${lib.getExe osConfig.programs.uwsm.package} app -s a -- ${steam-dgpu}";
        };
      };
      configFile = {
        "freerdp/sdl-freerdp.json".source = ../../../dotfiles/freerdp/sdl-freerdp.json;
        # Default terminal for xdg-terminal-exec.
        "xdg-terminals.list".text = "com.mitchellh.ghostty.desktop\n";
      };
    };

    home.packages = [steam-gamescope];
  };
}
