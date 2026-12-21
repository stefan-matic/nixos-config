{ inputs, ... }:

# Hermes Agent (Nous Research) - CLI + Electron desktop app.
# https://hermesagent.com/docs/getting-started/nix-setup
#
# No services.hermes-agent backend: the desktop app spawns its own.
# State lives in ~/.hermes (programs.hermes-agent exports HERMES_HOME).
# Built from source (no binary cache) - first rebuild is slow.

{
  imports = [ inputs.hermes-agent.homeManagerModules.default ];

  programs.hermes-agent = {
    enable = true;
    desktop.enable = true;
  };
}
