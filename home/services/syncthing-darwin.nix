{ config, lib, ... }:

let
  unraid = "2T25XJC-SXWEDMA-DF4P57K-55AQCXQ-2MYHHLJ-IXF24KU-HNMUWRN-4W2R3AY";
  zvijer = "TN2E6I3-L5GQH6N-4N72GYO-64LQ2C3-KMIDSWX-WFVF6XE-TPR2JT7-UJIQNQ6";
  home = config.home.homeDirectory;
in
{
  # home-manager starts it as a "Background" process, which macOS throttles:
  # filling ~/Workspace ran at 3 files/s instead of about 100.
  launchd.agents.syncthing.config.ProcessType = lib.mkForce "Interactive";

  # Native Syncthing, replacing the hand-created Docker container that used
  # to run this (image syncthing/syncthing, config in ~/Docker/syncthing).
  #
  # Why native rather than Docker:
  #   - home-manager's module has a real darwin branch, so this is a launchd
  #     agent that starts at login -- Docker Desktop had to be running first.
  #   - The container bind-mounted all of /Users/stefanmatic and could not
  #     create directories under the 0555 Go module cache, so the folder sat
  #     in a permission-denied retry loop every 16 minutes.
  #   - A Linux VM is a lot of machinery for one small Go daemon.
  #
  # Folder IDs must match the ones on UNRAID exactly; they are the same IDs
  # ZVIJER uses in hosts/zvijer/configuration.nix. Paths differ because this
  # is a Mac: the linux "dotfiles" folder is the whole home directory, which
  # would fight macOS' own dotfiles, so it stays parked in ~/Sync.
  services.syncthing = {
    enable = true;

    # Reuse the identity the Docker instance already had, so UNRAID sees the
    # same device rather than an unknown one needing re-approval.
    # Device ID: U7C2CIJ-562RSFS-IQRWMCH-ANQRJPC-DZBODXZ-3BIAVDM-K7N7XBQ-VZOEHQA
    cert = "${home}/Docker/syncthing/config/cert.pem";
    key = "${home}/Docker/syncthing/config/key.pem";

    # This file is the source of truth; anything added through the web GUI
    # is reverted on the next activation.
    overrideDevices = true;
    overrideFolders = true;

    settings = {
      devices.unraid = {
        id = unraid;
        # Fixed address so it also connects directly over the home VPN.
        addresses = [
          "tcp://10.100.22.10:22000"
          "dynamic"
        ];
      };

      # Only for Workspace: direct link for when both are at home.
      devices.zvijer = {
        id = zvijer;
        addresses = [
          "tcp://10.100.10.10:22000"
          "dynamic"
        ];
      };

      folders = {
        "Claude Code" = {
          id = "crwsq-yjurj";
          path = "${home}/.claude";
          devices = [ "unraid" ];
        };

        "Workspace" = {
          id = "workspace-v2";
          path = "${home}/Workspace";
          devices = [
            "unraid"
            "zvijer"
          ];
          rescanIntervalS = 86400; # the watcher picks up live changes
          # Receive-only until this laptop's old copy is checked for stale
          # files. Remove the line to sync laptop work back.
          type = "receiveonly";
        };

        # The home-directory folder. Despite the id it is not the flake
        # checkout -- on ZVIJER its path is /home/stefanmatic/ and the
        # allowlist .stignore in ./syncthing-stignore.nix narrows it to about
        # ten dotfiles. Same shape here, pointed at the real home so the
        # paths line up with linux.
        "dotfiles" = {
          id = "dotfiles";
          label = "Linux - dotfiles";
          path = home;
          devices = [ "unraid" ];
        };
      };
    };
  };
}
