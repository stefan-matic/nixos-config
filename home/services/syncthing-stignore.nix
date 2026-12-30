# Allowlist .stignore for the syncthing "dotfiles" folder, whose path is the
# whole home directory (ZVIJER, t14, starlabs, macbook). Everything is
# ignored except the paths re-included with `!`. First match wins, so the
# narrower ignores have to come before the broader includes.
#
# Every `!` include MUST be rooted and top-level: `!/name`, no further `/`.
# Syncthing only skips ignored directories when all negations look like
# that. A single unrooted or nested include (`!.ssh`, `!/.config/x/y`) makes
# it walk and inotify-watch every directory under home -- ~1.2M on ZVIJER,
# over twice fs.inotify.max_user_watches -- and the watcher then fails for
# every folder. That is why espanso's private matches live at a top-level
# path and reach espanso through a symlink.
#
# ~/.dotfiles is left out on purpose: it is a git checkout, and git alone
# syncs it. When syncthing did, a laptop that came back after weeks replaced
# the git index and flake.lock on ZVIJER with its old ones.
#
# .stignore is per-device and never itself synced, so the platforms may
# differ; the isDarwin blocks hold the platform-specific entries.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  home = config.home.homeDirectory;
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
in
{
  home.file.".stignore".text = ''
    // gnupg lockfiles are per-machine noise
    /.gnupg/**/*.lock
    /.gnupg/**/.#lk*
  ''
  + lib.optionalString isDarwin ''

    // MAC-ONLY: both are written by home-manager here as /nix/store
    // symlinks, and gpg-agent.conf points at pinentry_mac which does not
    // exist on linux. Syncing either would land a dangling symlink on
    // ZVIJER and break gpg there.
    /.gnupg/gpg-agent.conf
    /.gnupg/gpg.conf
  ''
  + ''

    !/.gitconfig
    !/.ssh
    !/.aws
    !/.kube
    !/.z
    !/.zsh_history
    !/.gnupg
    !/.espanso-private.yml
    !/.claude.json
    **/.local/**
    **
  '';

  # The synced copy sits at a top-level path (see above); espanso reads
  # every *.yml in its match directory, symlinks included.
  home.file.".config/espanso/match/private.yml".source =
    config.lib.file.mkOutOfStoreSymlink "${home}/.espanso-private.yml";
}
