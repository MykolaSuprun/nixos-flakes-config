_: {
  perSystem = {pkgs, ...}: let
    cache = import ../../cache.nix;
  in {
    packages.nixos-build = pkgs.writeShellApplication {
      name = "nixos-build";
      runtimeInputs = with pkgs; [nh git jq coreutils libnotify];
      text = ''
        usage() {
          cat <<'HELP'
        Usage: nixos-build [--build-only] [--no-commit] [--flake-dir DIR]
          --build-only  Build and report the system store path
          --no-commit   Switch without committing the configuration
          --flake-dir   Use this checkout (default: FLAKE_REF, NIXOS_CONF_DIR,
                        or ~/workspaces/src/nixconf)
          -h, --help    Show this help
        NIXOS_BUILD_EXTRA_ARGS passes whitespace-separated arguments to Nix.
        Builds with extra arguments skip the automatic commit.
        HELP
        }

        log() { printf '[nixos-build] %s\n' "$*" >&2; }
        die() { log "$*"; exit 2; }

        flake_dir="''${FLAKE_REF:-''${NIXOS_CONF_DIR:-$HOME/workspaces/src/nixconf}}"
        build_only=false
        auto_commit=true
        while (( $# )); do
          case "$1" in
            -h|--help) usage; exit 0 ;;
            --build-only) build_only=true ;;
            --no-commit) auto_commit=false ;;
            --flake-dir)
              (( $# >= 2 )) || die "--flake-dir requires a directory."
              flake_dir=$2
              shift
              ;;
            *) die "Unknown argument: $1 (see --help)." ;;
          esac
          shift
        done

        cd -- "$flake_dir" || die "Cannot open checkout: $flake_dir"
        [[ -f flake.nix ]] || die "No flake.nix in $PWD"
        nix_args=(
          --accept-flake-config --show-trace
          --option extra-substituters "${builtins.concatStringsSep " " cache.trusted-substituters}"
          --option extra-trusted-public-keys "${builtins.concatStringsSep " " cache.trusted-public-keys}"
        )
        if [[ -n "''${NIXOS_BUILD_EXTRA_ARGS:-}" ]]; then
          read -r -a extra_args <<<"''${NIXOS_BUILD_EXTRA_ARGS}"
          nix_args+=("''${extra_args[@]}")
          auto_commit=false
        fi

        # A normal deployment uses the checked-in or explicitly updated lockfile.
        # Overrides can resolve a different graph and are exempt from auto-commit.
        if $auto_commit && ! $build_only; then
          nix_args+=(--no-update-lock-file)
          git rev-parse --verify HEAD >/dev/null
          config_state() {
            git rev-parse HEAD
            git diff --binary --no-ext-diff HEAD -- | sha256sum
          }
          before=$(config_state)
        else
          nix_args+=(--no-write-lock-file)
        fi

        scratch=$(mktemp -d)
        stage=Build
        SECONDS=0
        finish() {
          local status=$?
          rm -rf -- "$scratch"
          if (( status != 0 )); then
            log "$stage failed (exit $status, ''${SECONDS}s total)."
          fi
        }
        trap finish EXIT

        log "Building $PWD for the local host..."
        nh os build --out-link "$scratch/result" --diff never "$PWD" -- "''${nix_args[@]}"
        result=$(readlink -e -- "$scratch/result")
        log "Build finished in ''${SECONDS}s."
        if $build_only; then
          printf '%s\n' "$result"
          exit 0
        fi

        stage=Deployment
        # Stale Home Manager backups block activation.
        rm -f ~/.config/hypr/hyprland.conf.hm-back \
          ~/.gtkrc-2.0.hm-back \
          ~/.config/gtk-3.0/gtk.css.hm-back \
          ~/.config/gtk-4.0/gtk.css.hm-back

        elevation=()
        if [[ "''${NH_ELEVATION_STRATEGY:-auto}" == auto ]] && sudo_bin=$(command -v sudo); then
          elevation=(--elevation-strategy "$sudo_bin")
          if (( EUID != 0 )) && ! "$sudo_bin" -n -v </dev/null >/dev/null 2>&1; then
            log "Build ready. Deployment may prompt for sudo authentication in this terminal."
            timeout 3s notify-send --app-name=nixos-build "NixOS build ready" \
              "Return to the build terminal to authenticate and deploy." >/dev/null 2>&1 || true
          fi
        fi

        deploy_start=$SECONDS
        log "Switching to $result..."
        nh os switch "''${elevation[@]}" "$result"
        gen=$(basename -- "$(readlink -- /nix/var/nix/profiles/system)")
        gen="''${gen#system-}"
        gen="''${gen%-link}"
        log "Deployed generation $gen in $((SECONDS - deploy_start))s (''${SECONDS}s total)."

        stage="Configuration commit (deployment succeeded)"
        if ! $auto_commit; then
          log "Automatic commit disabled."
          exit 0
        fi
        after=$(config_state)
        if [[ "$after" != "$before" ]]; then
          log "Tracked configuration changed during the run. Review it before committing."
          exit 0
        fi

        # Only tracked files and files already staged for addition enter the commit.
        git add -u
        if git diff --cached --quiet; then
          log "No configuration changes to commit."
          exit 0
        fi
        msg="gen $gen"
        if ! git diff --cached --quiet -- flake.lock; then
          msg="$msg: updated flake.lock"
          if [[ -f flake.lock ]] && git cat-file -e HEAD:flake.lock; then
            updated_inputs=$(
              git show HEAD:flake.lock | jq -sr --slurpfile after flake.lock '
                def locked: .nodes | with_entries(select(.value.locked != null) | .value = .value.locked);
                (.[0] | locked) as $old | ($after[0] | locked) as $new
                | [($old + $new | keys[]) as $key | select($old[$key] != $new[$key]) | $key]
                | join(",")
              '
            )
            if [[ -n "$updated_inputs" ]]; then
              msg="$msg [$updated_inputs]"
            fi
          fi
        fi
        changed_files=$(git diff --cached --name-only | paste -sd, -)
        msg="$msg; changed [$changed_files]"
        git commit -m "$msg"
        log "Committed $(git rev-parse --short HEAD)."
        untracked=$(git ls-files --others --exclude-standard)
        if [[ -n "$untracked" ]]; then
          log "Untracked files excluded from the commit:"
          printf '  %s\n' "$untracked" >&2
        fi
      '';
    };
  };
}
