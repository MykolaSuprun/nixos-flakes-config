# Ovis's release binary contains the CLI, herdr-core TUI and web server.
# Pin the official release assets separately: the hashes below are from the
# v0.5.13 GitHub release asset digests, not hashes of a floating branch.
_: {
  perSystem = {
    config,
    pkgs,
    ...
  }: let
    inherit (pkgs) lib;
    version = "0.5.13";
    releases = "https://github.com/devswha/ovis/releases/download/v${version}";
    platforms = {
      x86_64-linux = {
        suffix = "linux-x64";
        server = "sha256-XnUaVAv98k8YPAjB0YCgDZHrq+v6+mEvzXZOvHtvTq4=";
        pty = "sha256-GH4c9WiGLZBEjvrAVGVh660pRO5Sv5fSiU2wjjXD5n4=";
        keeper = "sha256-SFxA7vK0y6N0KTRxo8LQ0Igr7RR8uLgUpK2WXbO0MI0=";
      };
      aarch64-linux = {
        suffix = "linux-arm64";
        server = "sha256-bex3Lm0kzpKdZrVul91KwO14k9VdfAmNlGqEOhwG6dI=";
        pty = "sha256-2kkqYJQSTbsORHAQEo1oLR4g9kBbyuTYStab6HVUZEA=";
        keeper = "sha256-pOcYSjDXOb0GTbsTWBIswRuI7THEDWkjhnmIVcbAoI0=";
      };
    };
    platform =
      platforms.${pkgs.stdenv.hostPlatform.system}
      or (throw "ovis: unsupported system ${pkgs.stdenv.hostPlatform.system}");
    asset = name: hash:
      pkgs.fetchurl {
        url = "${releases}/${name}";
        inherit hash;
      };
    web = asset "ovis-dist.tar.gz" "sha256-4zySoLYr64b8XVwoW7KhXbILYgDebaqhEKXI45pVfqw=";
    pty = asset "ovis-pty-sidecar-${platform.suffix}" platform.pty;
    keeper = asset "ovis-acp-keeper-${platform.suffix}" platform.keeper;
  in {
    checks.ovis-tui =
      pkgs.runCommand "ovis-tui-smoke" {
        nativeBuildInputs = [config.packages.ovis pkgs.herdr-core pkgs.nodejs pkgs.util-linux];
      } ''
          export HOME="$TMPDIR/home"
          export XDG_CONFIG_HOME="$HOME/.config"
          export XDG_STATE_HOME="$HOME/.local/state"
          export XDG_RUNTIME_DIR="$TMPDIR/runtime"
          export HC_SESSION=ovis-nix-test
          export HC_SOCKET="$XDG_RUNTIME_DIR/core.sock"
        export HERDR_CONFIG_PATH=${../../dotfiles/herdr/config.toml}
          export TERM=xterm-256color
          mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_RUNTIME_DIR"
          chmod 700 "$XDG_RUNTIME_DIR"
          trap 'hc server stop --json >/dev/null 2>&1 || true' EXIT
          hc server start --json
          hc run --bg --name ovis-smoke \
            --label herdr.space=smoke-space --label herdr.tab=smoke-tab \
            -- ${pkgs.bash}/bin/bash -c 'printf "nixconf-ovis-check\\n"; exec sleep 60'
          node ${../../scripts/test-ovis-tui.mjs} ${config.packages.ovis}/bin/ovis "$HC_SESSION"
          hc ls | grep -F ovis-smoke >/dev/null
          touch "$out"
      '';

    checks.ovis-web =
      pkgs.runCommand "ovis-web-smoke" {
        nativeBuildInputs = [config.packages.ovis pkgs.herdr-core pkgs.nodejs];
      } ''
        export HOME="$TMPDIR/home"
        export XDG_CONFIG_HOME="$HOME/.config"
        export XDG_STATE_HOME="$HOME/.local/state"
        export XDG_RUNTIME_DIR="$TMPDIR/runtime"
        export HC_SESSION=ovis-nix-web-test
        export HC_SOCKET="$XDG_RUNTIME_DIR/core.sock"
        export HERDR_PLUGIN_CONFIG_DIR="$XDG_CONFIG_HOME/ovis"
        export HERDR_PLUGIN_STATE_DIR="$XDG_STATE_HOME/ovis"
        export OVIS_STATE_DIR="$HERDR_PLUGIN_STATE_DIR"
        export PORT=17317
        export HOST=127.0.0.1
        mkdir -p "$HOME" "$HERDR_PLUGIN_CONFIG_DIR" "$HERDR_PLUGIN_STATE_DIR" "$XDG_RUNTIME_DIR"
        chmod 700 "$XDG_RUNTIME_DIR"
        trap 'ovis stop >/dev/null 2>&1 || true; hc server stop --json >/dev/null 2>&1 || true' EXIT
        hc server start --json
        ovis start
        node --input-type=module -e '
          const base = "http://127.0.0.1:" + process.env.PORT;
          const page = await fetch(base);
          if (!page.ok || !(await page.text()).toLowerCase().includes("<!doctype html"))
            throw new Error("Ovis did not serve its web client");
          const health = await fetch(base + "/api/health");
          const body = await health.json();
          if (!health.ok || body.herdr?.runtime !== "herdr-core" ||
              body.herdr_core?.session !== process.env.HC_SESSION || !body.herdr_core?.running)
            throw new Error("Ovis did not connect to the test core: " + JSON.stringify(body));
        '
        touch "$out"
      '';

    packages.ovis = pkgs.stdenv.mkDerivation {
      pname = "ovis";
      inherit version;
      src = asset "ovis-server-${platform.suffix}" platform.server;

      nativeBuildInputs = [pkgs.autoPatchelfHook pkgs.makeWrapper];
      buildInputs = [pkgs.stdenv.cc.cc.lib pkgs.zlib];
      dontUnpack = true;
      dontBuild = true;
      # Bun's compiled server has an embedded payload which strip destroys.
      dontStrip = true;

      installPhase = ''
        runHook preInstall
        install -Dm755 "$src" "$out/libexec/ovis/ovis-server"
        install -Dm755 ${pty} "$out/libexec/ovis/bin/ovis-pty-sidecar"
        install -Dm755 ${keeper} "$out/libexec/ovis/bin/ovis-acp-keeper"
        mkdir -p "$out/libexec/ovis/dist" "$out/bin"
        tar -xzf ${web} -C "$out/libexec/ovis/dist" --no-same-owner
        test -f "$out/libexec/ovis/dist/index.html"

        # The upstream launcher invokes this entry point as `ovis-server plugin`.
        # Both old herdr and hc are installed here, so prefer the desktop's core.
        makeWrapper "$out/libexec/ovis/ovis-server" "$out/bin/ovis" \
          --add-flags plugin \
          --set-default OVIS_RUNTIME herdr-core \
          --set-default OVIS_HC_BIN ${lib.getExe' pkgs.herdr-core "hc"} \
          --set-default OVIS_AUTO_UPDATE 0 \
          --set-default OVIS_TELEMETRY 0 \
          --suffix PATH : ${lib.makeBinPath [pkgs.herdr-core pkgs.git pkgs.openssh]}
        runHook postInstall
      '';

      postFixup = ''
        # autoPatchelf can change helper bytes. Ovis verifies these records at
        # runtime, so record the final Nix-patched files, fetched above by hash.
        for helper in ovis-pty-sidecar ovis-acp-keeper; do
          helper_path="$out/libexec/ovis/bin/$helper"
          helper_sha=$(sha256sum "$helper_path" | cut -d ' ' -f 1)
          printf '{"sha256":"%s","version":"%s"}\n' "$helper_sha" "$version" > "$helper_path.json"
        done
      '';

      doInstallCheck = pkgs.stdenv.buildPlatform.canExecute pkgs.stdenv.hostPlatform;
      installCheckPhase = ''
        runHook preInstallCheck
        export HOME="$TMPDIR/home"
        export XDG_CONFIG_HOME="$HOME/.config"
        export XDG_STATE_HOME="$HOME/.local/state"
        export XDG_RUNTIME_DIR="$TMPDIR/runtime"
        mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$XDG_RUNTIME_DIR"
        test "$("$out/bin/ovis" --version)" = "$version"
        "$out/bin/ovis" tui --help | grep -F 'tui' >/dev/null
        for helper in ovis-pty-sidecar ovis-acp-keeper; do
          helper_path="$out/libexec/ovis/bin/$helper"
          helper_sha=$(sha256sum "$helper_path" | cut -d ' ' -f 1)
          grep -F "\"sha256\":\"$helper_sha\"" "$helper_path.json" >/dev/null
        done
        runHook postInstallCheck
      '';

      meta = {
        description = "Terminal and browser clients for herdr-core";
        homepage = "https://github.com/devswha/ovis";
        changelog = "https://github.com/devswha/ovis/releases/tag/v${version}";
        license = lib.licenses.mit;
        mainProgram = "ovis";
        platforms = builtins.attrNames platforms;
        sourceProvenance = [lib.sourceTypes.binaryNativeCode];
      };
    };
  };
}
