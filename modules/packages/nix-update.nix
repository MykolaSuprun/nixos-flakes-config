_: {
  perSystem = {pkgs, ...}: {
    packages.nix-update = pkgs.writeShellApplication {
      name = "nix-update";
      runtimeInputs = with pkgs; [nix jq fzf coreutils diffutils];
      text = ''
        usage() {
          cat <<'HELP'
        Usage: nix-update [--dry-run] [--flake-dir DIR] [--all | INPUT...]
          No inputs     Select inputs interactively (Escape cancels)
          --all        Update every input explicitly
          --dry-run    Preview the lockfile diff without changing flake.lock
          --flake-dir  Use this checkout (default: NIXOS_CONF_DIR or ~/workspaces/src/nixconf)
          -h, --help   Show this help
        HELP
        }

        log() { printf '[nix-update] %s\n' "$*" >&2; }
        die() { log "$*"; exit 2; }

        flake_dir="''${NIXOS_CONF_DIR:-$HOME/workspaces/src/nixconf}"
        update_all=false
        dry_run=false
        inputs=()
        while (( $# )); do
          case "$1" in
            -h|--help) usage; exit 0 ;;
            --all) update_all=true ;;
            --dry-run) dry_run=true ;;
            --flake-dir)
              (( $# >= 2 )) || die "--flake-dir requires a directory."
              flake_dir=$2
              shift
              ;;
            -*) die "Unknown option: $1 (see --help)." ;;
            *) inputs+=("$1") ;;
          esac
          shift
        done

        if $update_all && (( ''${#inputs[@]} )); then
          die "Choose either --all or specific inputs."
        fi
        cd -- "$flake_dir" || die "Cannot open checkout: $flake_dir"
        [[ -f flake.nix ]] || die "No flake.nix in $PWD"
        log "Checkout: $PWD"

        if ! $update_all && (( ''${#inputs[@]} == 0 )); then
          [[ -t 0 ]] || die "Specify input names or --all for non-interactive use."
          log "Reading flake inputs..."
          available=$(nix flake metadata --json --accept-flake-config --no-write-lock-file \
            | jq -r '.locks as $locks | $locks.nodes[$locks.root].inputs // {} | keys[]')
          [[ -n "$available" ]] || die "This flake has no inputs."
          if selected=$(fzf --multi --prompt='flake inputs > ' --layout=reverse \
              --header='Tab: select | Ctrl-A: select all | Enter: update | Esc: cancel' \
              --bind='ctrl-a:select-all' <<<"$available"); then
            [[ -n "$selected" ]] || die "No inputs selected."
            mapfile -t inputs <<<"$selected"
          else
            status=$?
            if [[ "$status" == 130 || "$status" == 1 ]]; then
              log "Cancelled."
            else
              log "Input picker failed (exit $status)."
            fi
            exit "$status"
          fi
        fi

        scratch=$(mktemp -d)
        trap 'rm -rf -- "$scratch"' EXIT
        before="$scratch/before"
        after=flake.lock
        update_flags=(--accept-flake-config)
        if [[ -f flake.lock ]]; then
          cp -- flake.lock "$before"
        else
          touch "$before"
        fi
        if $dry_run; then
          after="$scratch/preview"
          update_flags+=(--output-lock-file "$after")
          log "Previewing changes to flake.lock."
        fi

        target="''${inputs[*]}"
        if $update_all; then target="all inputs"; fi
        log "Resolving $target..."
        SECONDS=0
        if nix flake update "''${update_flags[@]}" "''${inputs[@]}"; then
          log "Resolution finished in ''${SECONDS}s."
        else
          status=$?
          log "Update failed after ''${SECONDS}s (exit $status)."
          exit "$status"
        fi

        if [[ ! -f "$after" ]] || cmp -s -- "$before" "$after"; then
          log "No lockfile changes from this run."
        else
          status=0
          diff -u --label 'flake.lock (before)' --label 'flake.lock (after)' -- "$before" "$after" || status=$?
          if (( status > 1 )); then exit "$status"; fi
          if $dry_run; then
            log "Preview complete. flake.lock was not written."
          else
            log "Updated flake.lock."
          fi
        fi
      '';
    };
  };
}
