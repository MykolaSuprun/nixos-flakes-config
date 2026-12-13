# nixos-flakes-config

Personal NixOS configuration managed with [flake-parts](https://github.com/hercules-ci/flake-parts) and [import-tree](https://github.com/vic/import-tree). All files under `flake/` are auto-discovered — no manual registration needed.

Uses [Determinate Nix](https://determinate.systems/) on all hosts.

## Hosts

| Host | Description |
|------|-------------|
| `geks-nixos` | Main desktop (AMD, NixOS, Hyprland) |
| `geks-zenbook` | Laptop (Intel, NixOS, Hyprland) |
| `geks-wsl` | WSL2 minimal environment |

## Disk layout (geks-nixos and geks-zenbook)

Both physical hosts use the layout declared in `modules/hosts/<host>/disk.nix`,
applied by [disko](https://github.com/nix-community/disko) at install time:

```
GPT
├── ESP        512 MiB   vfat    /boot         umask=0077
└── cryptroot  remainder LUKS2 → btrfs
    ├── @          →  /          compress=zstd:3, noatime
    ├── @home      →  /home      compress=zstd:3, noatime
    ├── @nix       →  /nix       compress=zstd:3, noatime
    ├── @log       →  /var/log   compress=zstd:3, noatime  (neededForBoot)
    └── @swap      →  /.swapvol  noatime   (geks-zenbook only — 32 GiB swapfile for hibernation)
```

---

## Installing NixOS from scratch

The `nixos-install` script handles everything: disk partitioning, LUKS2 encryption,
btrfs formatting, and installation of the exact configuration defined in this flake.

### Step 1 — Create a bootable USB

There are two options. Both produce a USB you boot to get a shell, then continue with Step 2.

#### Option A (recommended) — nixos-installer ISO (offline, no internet required)

Build a custom ISO that bundles `nixos-install`, `nvim`, `tmux`, **the pre-built system
closures for `geks-nixos` and `geks-zenbook`, and the pre-built disko format scripts**.
Installation is fully offline — no nix evaluation or network access at install time.

> **Requires a 32 GB+ USB drive** (two full NixOS system closures are bundled).

```sh
nix run github:MykolaSuprun/nixos-flakes-config#nixos-iso
```

This builds `modules/hosts/installer.nix`. The ISO lands in `./result/iso/`. Flash it:

```sh
nix run github:MykolaSuprun/nixos-flakes-config#nixos-flash -- ./result/iso/nixos-installer-*.iso
```

Or let the flash picker find it automatically:

```sh
nix run github:MykolaSuprun/nixos-flakes-config#nixos-flash
```

#### Option B — Standard NixOS minimal ISO (internet required during install)

Download the latest **NixOS minimal ISO** from <https://nixos.org/download>
(x86\_64-linux, "Minimal ISO image").

Flash it to USB:

```sh
nix run github:MykolaSuprun/nixos-flakes-config#nixos-flash -- ~/Downloads/nixos-minimal-*.iso
```

`nixos-install` and all system packages are fetched from binary caches during Step 2.

### Step 2 — Boot the USB and run the installer

Boot the target machine from the USB. Once at the shell:

- **Option A** (nixos-installer ISO): `nixos-install` is already in `$PATH`:

  ```sh
  nixos-install
  ```

  Installs entirely offline — no network access needed.

- **Option B** (standard NixOS ISO): fetch and run the installer:

  ```sh
  nix run --extra-experimental-features "nix-command flakes" github:MykolaSuprun/nixos-flakes-config#nixos-install
  ```

  Binary caches (nixos.org, nix-community, Determinate) are configured automatically
  so nothing needs to be compiled from source. Internet access is required.

The script will interactively:

1. Configure Nix settings (offline: ISO has settings pre-configured — nothing written;
   online: writes binary caches to `~/.config/nix/nix.conf`)
2. Discover installable hosts (offline: reads `/etc/nixos-installer-systems.json` from the
   ISO — no nix invocation; online: evaluates the flake) — pick via fzf
3. List all attached disks — pick the installation target
   (**⚠ ALL DATA ON THE SELECTED DISK WILL BE PERMANENTLY AND IRREVERSIBLY ERASED**)
4. Ask for explicit confirmation (`yes` to proceed)
5. **Offline path**: runs the pre-built disko format script (device patched at runtime
   via `sed`) to partition/format/mount the disk, then calls `nixos-install
   --no-channel-copy --system` to copy the pre-built closure and install the bootloader
   — zero nix evaluations, no network.
   **Online path**: runs `disko-install --flake` which partitions, formats, and installs
   in one step using binary caches.

To force a specific flake source (online path only):

```sh
FLAKE_REF=/path/to/nixconf nixos-install
# or from any machine with Nix:
FLAKE_REF=/path/to/nixconf nix run github:MykolaSuprun/nixos-flakes-config#nixos-install
```

### Step 3 — Reboot and change passwords

After the installer finishes, reboot:

```sh
sudo reboot
```

Log in. The initial password for all accounts is **`nixos`** — change it immediately:

```sh
passwd          # change mykolas password
sudo passwd     # change root password
```

| Account | Initial password |
|---------|-----------------|
| `mykolas` | `nixos` |
| `root` | `nixos` |

> Both hosts set `users.mutableUsers = true`. `initialPassword` only applies on first
> user creation — subsequent `nixos-rebuild switch` runs will never reset it. However
> the plain-text value is world-readable in the Nix store, so change it before the
> machine goes online.

### Step 4 — (geks-zenbook only) Enable hibernation

The btrfs swapfile's physical extent offset cannot be known statically — it is
determined at format time. After the first boot:

```sh
sudo btrfs inspect-internal map-swapfile -r /.swapvol/swapfile
```

Add the printed integer to `modules/hosts/geks-zenbook/configuration.nix`:

```nix
boot.kernelParams = [ "resume_offset=<N>" ];
```

Then rebuild and switch:

```sh
nixos-build
```

---

## Day-to-day commands

### Build the nixos-installer ISO

Builds a custom ISO with `nixos-install`, `nvim`, `tmux`, and the **pre-built system
closures + disko format scripts for all installable hosts** bundled in. The resulting
ISO supports fully offline installation — no internet access or nix evaluation needed
during `nixos-install`.

> **Requires a 32 GB+ USB drive.**  Build time is long (two full system closures).

```sh
nixos-iso               # auto-detect: local git repo if available, else GitHub
nixos-iso --local       # force local checkout (repo root or $NIXOS_CONF_DIR)
nixos-iso --github      # force GitHub
# or without a local install:
nix run github:MykolaSuprun/nixos-flakes-config#nixos-iso -- --github
FLAKE_REF=. nix run .#nixos-iso
```

### Build and switch the running system

Builds with `nh`, then activates the built system and reports the generation and
elapsed time. If deployment may need sudo authentication, the script prints a
terminal message and tries to send a desktop notification. A successful switch
commits tracked changes as `gen N` if the checkout still matches the build.

```sh
nixos-build
nixos-build --build-only
nixos-build --no-commit
```

Or from any machine with Nix:

```sh
nix run github:MykolaSuprun/nixos-flakes-config#nixos-build
```

### Validate configs without switching

Dry-run eval per host and/or full `nix flake check`, with host multi-select via fzf:

```sh
nixos-check
# or:
nix run github:MykolaSuprun/nixos-flakes-config#nixos-check
```

### Rebuild from GitHub (no local checkout needed)

Pick a host and action (`switch` / `boot` / `test` / `dry-activate`) via fzf:

```sh
nix run github:MykolaSuprun/nixos-flakes-config#nixos-remote-build
```

Set `FLAKE_REF=.` to use a local tree instead:

```sh
FLAKE_REF=. nix run .#nixos-remote-build
```

### Update flake inputs

Select inputs with fzf (Tab = multi-select, Ctrl-A = all, Escape = cancel).
The command reports the elapsed time and shows the lockfile diff for that run.

```sh
nix-update
nix-update nixpkgs home-manager
nix-update --all
nix-update --dry-run nixpkgs
# or:
nix run github:MykolaSuprun/nixos-flakes-config#nix-update
```

### Using a local checkout for any script

```sh
FLAKE_REF=. nix run .#nixos-install
FLAKE_REF=. nix run .#nixos-check
FLAKE_REF=. nix run .#nixos-build
FLAKE_REF=. nix run .#nixos-remote-build
nix run .#nixos-flash
```

---

## Repository structure

Dendritic layout: every `.nix` file under `modules/` is a flake-parts module
(auto-imported by import-tree). Features contribute to
`flake.modules.nixos.<aspect>` / `flake.modules.homeManager.<aspect>`; every host
imports all aspects and turns them on with `myconf.*` / `hyprconf.*` flags.

```
modules/
  flake/           # flake plumbing: host builder (hosts.nix), overlays, checks,
                   #   formatter (treefmt), systems, templates
  hosts/<host>/    # configurations.nixos.<host>: default.nix (overlays, host-only
                   #   imports), configuration.nix, hardware.nix, disk.nix, home.nix
  hosts/installer.nix
  system/          # nix daemon, packages, audio, secrets, bees, lianli
  desktop/         # hyprland/, core/ (apps, gaming), qs-flow, rofi, terminals/, ...
  theme/           # catppuccin/, stylix/, fonts
  dev/             # git, shell, ssh, herdr, opencode, nix-index, dev packages
  users/mykolas.nix  # identity, gpg-agent, shared session variables
  packages/        # CLI tools: nixos-build/check/install/iso/flash/remote-build, ...
  private.nix      # gated modules from the private flake inputs
dotfiles/          # live-linked / sourced config files (Hyprland Lua, herdr, uwsm, ...)
lib/               # helper functions (live-links, opencode toolbox)
overlays/          # nixpkgs overlays (composed into overlays.default)
scripts/           # standalone scripts + tests
cache.nix          # single source of truth for binary-cache substituters/keys
templates/         # nix flake init templates (go, haskell, python-uv, scala, java)
```

Formatting and linting: `nix fmt` (alejandra, deadnix, statix, stylua,
shellcheck, shfmt, ruff); `nix flake check` enforces it and builds every host.

---

## ChatGPT desktop + Codex CLI (latest upstream overlays)

`overlays/chatgpt.nix` and `overlays/codex.nix` pin the latest upstream
OpenAI releases ahead of the locked nixpkgs (as of 2026-12-11: ChatGPT
26.1209.22210 + primary runtime 26.1209.12334; Codex CLI 0.177.1 vs locked
26.1123.101703 / 0.174.0). Both are thin attr overrides of nixpkgs'
packaging — chatgpt replaces `passthru.sources` (app deb + primary runtime)
and retargets two drifted bundle anchors; codex bumps version/src/
buildCommit/cargoHash of the source build. Bump procedures are documented
in each overlay's header.

`modules/desktop/chatgpt.nix` installs the app when `myconf.chatgpt.enable`
is set (currently on geks-nixos). The nixpkgs launcher stages bundled
plugins in a writable cache. Until the locked unstable Tectonic build is
fixed, the module selects the same Tectonic version from stable. Codex
ships via `modules/dev/packages.nix` (`pkgs.codex`), and ChatGPT embeds
that same overlayed `codex`/`codex-code-mode-host`.

The nixpkgs package uses the desktop's `NIXOS_OZONE_WL` setting and does not
include the former custom pet window rule or the XWayland preference, so pet
positioning and interaction may differ.

---

## Strata — local LLM inference (geks-nixos)

The Strata package overlay and Home Manager module live in `nixconf-private`
(`overlays.strata` and `homeManagerModules.strata`), following OpenPets. The
geks-nixos host applies the overlay, imports the gated module and enables:

```nix
myconf.strata = {
  enable = true;
  backend = "hip-rx7900";
  clients.enable = true;
};
```

The private module includes the image-decoder packaging fix, distinct Custom
model names and protected loading of prepared custom weights. It installs
`strata-clients`, `opencode-strata`, `pi-strata` and `claude-strata` (`cc-strata`).
Load a model in the desktop app, then run a client launcher; it refreshes all
installed model choices and connects to that desktop's current API port.
`strata-clients list` shows the exact IDs. Model weights and client catalogs stay
runtime data; `opencode.jsonc` stays untouched. See the private README for setup
and verification.

The private input is pinned to a published revision in `flake.lock`. After
publishing private module updates, run `nix flake update nixconf-private` and
validate the affected host before rebuilding.

---

## fzf keybindings (all interactive scripts)

| Key | Action |
|-----|--------|
| `j` / `k` | Down / Up |
| `g` / `G` | First / Last |
| `Ctrl-d` / `Ctrl-u` | Half-page down / up |
| `Tab` | Multi-select (where applicable) |
| `Enter` | Confirm |
| `Esc` / `Ctrl-c` | Abort |
