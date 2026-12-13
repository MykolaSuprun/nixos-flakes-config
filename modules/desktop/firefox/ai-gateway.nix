# ai-gateway's Read Aloud add-on, installed through Flow the way Flow Studio
# is: a built-in add-on (no signature, listed in about:addons), from the
# source the ai-gateway input already holds, so it always matches the gateway
# the host runs. It follows services.ai-gateway.
{inputs, ...}: {
  flake.modules.homeManager.firefox = {
    config,
    lib,
    ...
  }: let
    cfg = config.myconf.firefox;
    # The add-on's directory also holds the Go that embeds it and its tests;
    # a browser needs neither.
    src = builtins.path {
      name = "ai-gateway-read-aloud";
      path = "${inputs.ai-gateway}/firefox";
      filter = path: _type: !(lib.hasSuffix ".go" path || lib.hasSuffix ".test.mjs" path);
    };
  in {
    options.myconf.firefox.flow.aiGateway.enable = lib.mkOption {
      type = lib.types.bool;
      default = config.services.ai-gateway.enable or false;
      defaultText = lib.literalExpression "config.services.ai-gateway.enable";
      description = "Install ai-gateway's Read Aloud add-on as a Flow built-in add-on.";
    };

    config = lib.mkIf (cfg.enable && cfg.flow.enable && cfg.flow.aiGateway.enable) {
      myconf.firefox.flow.extensions = [{inherit src;}];
    };
  };
}
