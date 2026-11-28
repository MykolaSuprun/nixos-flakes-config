# Temporary workarounds for packages broken on Nixpkgs updates.
# Drop each entry once Nixpkgs builds the package again.
_final: prev:
{
  # The new Cargo setup hook forces undeclared system libraries (first zstd)
  # into Herdr Desktop too. Its vendor tree already supplies those libraries.
  herdr-desktop = prev.herdr-desktop.overrideAttrs (_: {
    dontCargoUseSystemLibs = true;
  });

  # The new cargo-setup-hook (cargoUseSystemLibs) forces system aws-lc, zstd,
  # oniguruma, libgit2, ... for every Rust package, but codex 0.167.0 only
  # provides openssl. Unset the toggles so the crates build their vendored
  # copies again, as they did before the hook change.
  codex = prev.codex.overrideAttrs (old: {
    preBuild =
      (old.preBuild or "")
      + ''
        unset AWS_LC_SYS_USE_SYSTEM ZSTD_SYS_USE_PKG_CONFIG RUSTONIG_SYSTEM_LIBONIG \
          LIBGIT2_NO_VENDOR LIBSSH2_SYS_USE_PKG_CONFIG LIBSQLITE3_SYS_USE_PKG_CONFIG \
          SODIUM_USE_PKG_CONFIG SYSTEM_DEPS_BUILD_INTERNAL JEMALLOC_OVERRIDE \
          DUCKDB_DOWNLOAD_LIB DUCKDB_INCLUDE_DIR NGINX_SOURCE_DIR
      '';
  });
}
// prev.lib.optionalAttrs (prev.stdenv.hostPlatform.system == "x86_64-linux") {
  # Nixpkgs 78cc855 selects a Cabal-syntax version outside spdx's build bounds.
  # Use Hadolint's static release so the OpenCode toolbox can keep Hadolint.
  hadolint = prev.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "hadolint";
    version = "2.15.1";
    src = prev.fetchurl {
      url = "https://github.com/hadolint/hadolint/releases/download/v${finalAttrs.version}/hadolint-linux-x86_64";
      hash = "sha256-xxh9uU7u7KlWUZpq8XGtwxRTlBoed3lh9uaA9pfIxQc=";
    };
    dontUnpack = true;
    dontStrip = true;
    dontPatchELF = true;
    installPhase = ''
      runHook preInstall
      install -Dm755 "$src" "$out/bin/hadolint"
      runHook postInstall
    '';
    doInstallCheck = prev.stdenv.buildPlatform.canExecute prev.stdenv.hostPlatform;
    installCheckPhase = ''
      runHook preInstallCheck
      "$out/bin/hadolint" --version | grep -F ${finalAttrs.version}
      runHook postInstallCheck
    '';
    meta =
      prev.hadolint.meta
      // {
        platforms = ["x86_64-linux"];
        sourceProvenance = [prev.lib.sourceTypes.binaryNativeCode];
      };
  });
}
