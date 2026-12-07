_: {
  flake.modules.nixos.docker-sbx = {
    config,
    lib,
    pkgs,
    ...
  }: {
    options.myconf.nixos.docker-sbx.enable = lib.mkEnableOption "Docker Sandboxes for local agents";

    config = lib.mkIf config.myconf.nixos.docker-sbx.enable {
      environment.systemPackages = [pkgs.docker-sbx];
    };
  };
}
