{inputs, ...}: {
  flake.modules.nixos.hyprland = {
    pkgs,
    config,
    lib,
    ...
  }: let
    hypr_pkgs = inputs.hyprland.packages.${pkgs.stdenv.hostPlatform.system};
  in {
    options = {
      hyprconf = {
        # Host variant for host-conditional Hyprland settings (monitors, GPUs).
        # The HM option of the same name defaults to this value.
        target = lib.mkOption {
          type = lib.types.nullOr (lib.types.enum ["geks-zenbook" "geks-nixos"]);
          default = null;
          description = "Target system determining hyprland configuration variant";
          example = "geks-zenbook";
        };
        hyprland = {
          enable = lib.mkEnableOption "enables hyprland config";
        };
      };
    };
    config = lib.mkIf config.hyprconf.hyprland.enable {
      programs = {
        hyprland = {
          enable = true;
          withUWSM = true;
          # Apply the same GPU and cursor settings to direct TTY launches.
          # UWSM sessions load these settings through ~/.config/uwsm.
          package = let
            hypr-wrapped = pkgs.symlinkJoin {
              name = "hyprland-render-gpu-wrapped";
              version = hypr_pkgs.hyprland.version;
              paths = [hypr_pkgs.hyprland];
              nativeBuildInputs = [pkgs.makeWrapper];
              postBuild = ''
                mv $out/bin/start-hyprland $out/bin/.start-hyprland-unwrapped
                makeWrapper $out/bin/.start-hyprland-unwrapped $out/bin/start-hyprland \
                  --run '[ -f "$HOME/.config/hypr/render-gpu-env.sh" ] && . "$HOME/.config/hypr/render-gpu-env.sh" || true' \
                  --run '[ -f "$HOME/.config/hypr/cursor-env.sh" ] && . "$HOME/.config/hypr/cursor-env.sh" || true'
              '';
            };
            # The nixpkgs hyprland module introspects `override` (genFinalPackage)
            # and re-applies { enableXWayland }: return the FULL merged value
            # (self-referential) so meta/providedSessions/override survive the
            # module's plumbing. meta passthrough keeps lib.getExe pointing at
            # bin/Hyprland (capital H); providedSessions satisfies sessionPackages.
            final =
              hypr-wrapped
              // {
                override = _: final;
                # meta passthrough for mainProgram (lib.getExe → bin/Hyprland),
                # but pin outputsToInstall to `out`: the original lists "man"
                # too, and man-db's buildenv resolves drv.man → missing here.
                meta = hypr_pkgs.hyprland.meta // {outputsToInstall = ["out"];};
                providedSessions = hypr_pkgs.hyprland.providedSessions or ["hyprland"];
              };
          in
            final;
          portalPackage = hypr_pkgs.xdg-desktop-portal-hyprland;
          xwayland.enable = true;
        };
        uwsm = {
          enable = true;
        };
      };

      services = {
        dbus.implementation = "broker";
      };

      # KDED 6 still reads kded5rc. Home Manager owns GTK settings in both
      # desktop sessions; KDE's bridge otherwise restores Breeze cursors.
      # A system default preserves unrelated entries in the user's kded5rc.
      environment.etc."xdg/kded5rc".text = ''
        [Module-gtkconfig][$i]
        autoload=false
      '';
    };
  };
}
