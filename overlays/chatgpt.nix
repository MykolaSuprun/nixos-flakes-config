# chatgpt (OpenAI's desktop app, the Codex app) pinned to the latest
# upstream release, ahead of the locked nixpkgs.
#
# Locked nixpkgs carries 26.1123.101703; upstream's current release is
# 26.1209.22210 (2026-12-11, deb `Packages` index + Sparkle appcast agree).
# Unlike the pre-2026-10 hand-rolled overlay (see the vault's
# nixconf_chatgpt_backlog.md), nixpkgs now has full Linux packaging —
# dpkg unpack, asar bundle patching with drift guards, the writable-cache
# launcher and the Nix-managed primary runtime — so this overlay only
# replaces the pinned sources. nixpkgs' package.nix derives `version`,
# `src` and `passthru.primaryRuntime` from `finalAttrs.passthru.sources`
# / `.source`, so swapping `passthru.sources` re-pins the app deb and its
# primary runtime (here 26.1209.12334, the runtime nixpkgs' update.sh
# resolves via the app's Statsig config for this app version) without
# duplicating any packaging logic. Bundle-anchor drift in a future app
# build fails the build loudly rather than silently mis-patching.
#
# Bundle drift at 26.1209.22210: nixpkgs' postPatch forces the plugin-sync
# call's `"framework"===(0,…)` runtime-source argument to true (so bundled
# plugins sync from a writable copy, as on the read-only Windows runtime)
# with a count-1 guard. The new bundle inlines that expression at 3 sites:
# the sync_plugins call (the intended target) plus two telemetry-only
# protectedRuntime assignments. This overlay rewrites that one
# replaceInBundle line to target only the `a="sync_plugins",await <fn>(…)`
# call site, with its own count-1 guard (verified against the extracted
# 26.1209.22210 bundle: exactly the sync argument changes, `node --check`
# passes). The rename anchor drifted too: nixpkgs expects
# `.rename(staging,dest),dest}finally{` in the marketplace staging copy;
# 26.1209 has `.rename(a,n);return i.throwIfAborted(),n}catch(e){…}finally{`
# (disposal-pattern finally). The postPatch below retargets both the
# pattern and the replacement tail of that anchor, keeping nixpkgs' chmod
# insertion and its count-1 guard (new pattern verified unique in the
# extracted 26.1209.22210 asar). On the next bump, re-verify each
# replaceInBundle anchor in the extracted bundle before trusting the build.
#
# Composition note: this file sorts before codex.nix, so at this layer
# `super.codex` is still nixpkgs'. chatgpt's bundled-engine symlinks
# (resources/codex, resources/codex-code-mode-host, CODEX_CLI_PATH) must
# resolve to the codex this overlay chain finally installs — verified by
# building geks-nixos.pkgs.chatgpt and checking the symlink targets carry
# the codex.nix version.
#
# To bump: run nixpkgs' own updater against a copy of the sources below
# and paste the result back:
#   SOURCE_JSON=$PWD/source.json <locked-nixpkgs>/pkgs/by-name/ch/chatgpt/update.sh
# (the script queries the deb `Packages` indexes and appcast, prefetches
# hashes, and resolves the primary runtime per app version).
_self: super: let
  sources = {
    "aarch64-darwin" = {
      version = "26.1209.22210";
      src = {
        url = "https://persistent.oaistatic.com/codex-app-prod/ChatGPT-darwin-arm64-26.1209.22210.zip";
        hash = "sha256-vEedtV4+iQzGhXnfPmP4TdgmrpIv7OGXFx8LKDOfaXE=";
      };
    };
    "aarch64-linux" = {
      version = "26.1209.22210";
      src = {
        url = "https://persistent.oaistatic.com/codex-app-prod/linux/deb/pool/main/c/chatgpt/chatgpt_26.1209.22210_arm64.deb";
        hash = "sha256-51K7I5eHx3LG3IlqM95ndhjHRQCuCx2v5rYzw9Yo0lw=";
      };
      primaryRuntime = {
        version = "26.1209.12334";
        src = {
          url = "https://persistent.oaistatic.com/codex-primary-runtime/26.1209.12334/codex-primary-runtime-linux-arm64-26.1209.12334.tar.xz";
          hash = "sha256-nlPMouodR6R1EyTgm9ULcRitSBBcvxy/9WpGur15mmE=";
        };
      };
    };
    "x86_64-linux" = {
      version = "26.1209.22210";
      src = {
        url = "https://persistent.oaistatic.com/codex-app-prod/linux/deb/pool/main/c/chatgpt/chatgpt_26.1209.22210_amd64.deb";
        hash = "sha256-gO0/HKTMTz58x9jEe8Ps+DS84uZqfa4VZxAVNjHCh7o=";
      };
      primaryRuntime = {
        version = "26.1209.12334";
        src = {
          url = "https://persistent.oaistatic.com/codex-primary-runtime/26.1209.12334/codex-primary-runtime-linux-x64-26.1209.12334.tar.xz";
          hash = "sha256-XQAr98gbKqtHXFXf5RvGS6eEq3vB17jUyk2YCw9Uzjw=";
        };
      };
    };
  };
in
  if super.lib.hasAttr super.stdenv.hostPlatform.system sources
  then {
    chatgpt = super.chatgpt.overrideAttrs (old: {
      passthru = old.passthru // {inherit sources;};
      # Retarget nixpkgs' drifted anchors (see header): the framework
      # count-1 anchor (only the sync_plugins call argument may be forced
      # true, not the two telemetry-only protectedRuntime sites) and the
      # rename anchor (new bundle shape, same chmod insertion).
      postPatch =
        builtins.replaceStrings
        ['',\2}finally{'']
        ['';return \3.throwIfAborted(),\2}catch(\4){'']
        (builtins.replaceStrings
          [''\.rename\(([A-Za-z0-9_$]+),([A-Za-z0-9_$]+)\),\2\}finally\{'']
          [''\.rename\(([A-Za-z0-9_$]+),([A-Za-z0-9_$]+)\);return ([A-Za-z0-9_$]+)\.throwIfAborted\(\),\2\}catch\(([A-Za-z0-9_$]+)\)\{'']
          (builtins.replaceStrings
            [
              ''
                replaceInBundle 1 '"framework"===(0,' '!0||"framework"===(0,'
              ''
            ]
            [
              ''
                frameworkReplacements=0
                for js in app/.vite/build/*.js; do
                  grep -q '"sync_plugins"' "$js" || continue
                  before=$((grep -o '!0||"framework"===' "$js" || true) | wc -l)
                  sed -i -E 's/("sync_plugins",await [A-Za-z0-9_$]+\([^,]*,[^,]*,)"framework"===/\1!0||"framework"===/' "$js"
                  after=$((grep -o '!0||"framework"===' "$js" || true) | wc -l)
                  frameworkReplacements=$((frameworkReplacements + after - before))
                done
                if [[ $frameworkReplacements != 1 ]]; then
                  echo "expected 1 framework sync_plugins replacement, found $frameworkReplacements" >&2
                  exit 1
                fi
              ''
            ]
            (old.postPatch or "")));
    });
  }
  else {inherit (super) chatgpt;}
