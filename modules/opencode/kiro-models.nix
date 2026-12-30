# Kiro models offered to every OpenCode instance, from
# `kiro-cli chat --list-models`. OpenCode needs the list because the gateway's
# /v1/models response is not in Anthropic's discovery format.
let
  models = {
    "claude-opus-5.5" = "Claude Opus 5.5";
    "claude-sonnet-5.5" = "Claude Sonnet 5.5";
    "claude-haiku-5.5" = "Claude Haiku 5.5";
  };
in
builtins.mapAttrs (_: name: {
  inherit name;
  limit = {
    context = 1000000;
    output = 32000;
  };
}) models
