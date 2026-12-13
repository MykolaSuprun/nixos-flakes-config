# codex (OpenAI's terminal coding agent) bumped to the latest upstream
# release, ahead of the locked nixpkgs.
#
# Locked nixpkgs carries codex 0.174.0; upstream `rust-v0.177.1`
# (2026-12-11) is what this overlay pins. The bump is an attr override of
# nixpkgs' source build (not a prebuilt repack): nixpkgs' patches
# (nix-package-layout, nix-voice-runtime, no-daemon_auto_start), the
# librusty_v8 sandbox archives and the cargoDeps opusic-sys fix all still
# apply at 0.177.1 — verified 2026-12-11: all three patches apply cleanly,
# the Cargo.lock `v8` pin is unchanged (152.2.0, same rusty_v8 rev, so the
# locked librusty_v8 hashes stay valid) and opusic-sys is still 0.7.5.
# overlays/nixpkgs-fixes.nix composes after this file (alphabetical) and
# still applies its cargoUseSystemLibs env unset on top.
#
# To bump:
#   latest tag:  curl -s https://api.github.com/repos/openai/codex/releases/latest | jq -r .tag_name
#   commit:      curl -s https://api.github.com/repos/openai/codex/commits/<tag> | jq -r .sha
# Then set version + buildCommit below, put lib.fakeHash in src.hash and
# cargoHash, build `.#nixosConfigurations.geks-nixos.pkgs.codex`, and copy
# the hashes the failed builds report. Before trusting a bump, recheck:
#   - the three nixpkgs patches still apply (they are referenced from the
#     locked nixpkgs pkgs/by-name/co/codex/package.nix `patches` list);
#   - Cargo.lock's `v8` version/rev and opusic-sys version at the new rev —
#     if either changed, this overlay must also override the librusty_v8 /
#     librusty_v8_src_binding callPackage args (checksums:
#     third_party/v8/rusty_v8_<version>.sha256 in the codex repo) and the
#     nixpkgs cargoDeps patch may need rework.
_self: super:
if
  super.lib.elem super.stdenv.hostPlatform.system [
    "aarch64-darwin"
    "aarch64-linux"
    "x86_64-linux"
  ]
then {
  codex = super.codex.overrideAttrs (_old: {
    version = "0.177.1";
    # Full commit SHA of the rust-v0.177.1 tag; stamps CODEX_BUILD_COMMIT /
    # STABLE_GIT_COMMIT and the src rev via finalAttrs.
    buildCommit = "68bee04c62461278e97c4b88a9b04770aaa8539b";
    src = super.fetchFromGitHub {
      owner = "openai";
      repo = "codex";
      rev = "68bee04c62461278e97c4b88a9b04770aaa8539b";
      hash = "sha256-n6pZ7ZZAmWEpQPSavk2SpHnJ85xKPnItNott/hgXn3A=";
    };
    cargoHash = "sha256-VhI0Y14sF+WoMW8TF6tJe1/Km1qcJ0P582tU1Z3zsqs=";
  });
}
else {inherit (super) codex;}
