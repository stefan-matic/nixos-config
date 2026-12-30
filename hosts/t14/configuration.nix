{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:

let
  env = import ./env.nix { inherit pkgs; };
  inherit (env) systemSettings userSettings;
in

{
  imports = [
    ./hardware-configuration.nix
    ../_common/client.nix
    ./packages.nix # T14-specific system packages
    # Import DMS NixOS module
    inputs.dms.nixosModules.dank-material-shell
  ];

  options = {
    userSettings = lib.mkOption {
      type = lib.types.attrs;
      default = userSettings;
      description = "User settings including username";
    };

    systemSettings = lib.mkOption {
      type = lib.types.attrs;
      default = systemSettings;
      description = "System settings including hostname";
    };
  };

  config = {
    # Pass settings to child modules
    _module.args = {
      inherit systemSettings userSettings;
    };

    # Cap parallel build load: 14 GB RAM, nproc=12. The nix default max-jobs=auto
    # (=12) with cores=0 runs up to 12 heavy C++ derivations at once, each
    # spawning unlimited cc1plus threads, which OOM-kills the build (e.g.
    # kio-extras). max-jobs * cores = 8 stays under nproc and bounds peak RAM.
    nix.settings.max-jobs = 2;
    nix.settings.cores = 4;

    # Home-manager user configuration
    home-manager.extraSpecialArgs.terminalFontSize = 9; # Laptop screen
    home-manager.users.${userSettings.username} = {
      imports = [
        ../../home/stefanmatic.nix
        ../../user/wm/niri/laptop.nix
        ../../user/wm/dms/dankcalendar.nix
        ../../user/app/git/synced-repos.nix
      ];
    };

    # Bootloader configuration
    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    # Syncthing - system service for user
    services.syncthing = {
      enable = true;
      user = userSettings.username;
      dataDir = "/home/${userSettings.username}/.config/syncthing";
      configDir = "/home/${userSettings.username}/.config/syncthing";
      settings = {
        gui = {
          theme = "dark";
          user = userSettings.username;
        };
        devices = {
          unraid = {
            id = "2T25XJC-SXWEDMA-DF4P57K-55AQCXQ-2MYHHLJ-IXF24KU-HNMUWRN-4W2R3AY";
            # Fixed address so it also connects directly over the home VPN.
            addresses = [
              "tcp://10.100.22.10:22000"
              "dynamic"
            ];
          };
          # Only for Workspace: direct link for when both are at home.
          zvijer = {
            id = "TN2E6I3-L5GQH6N-4N72GYO-64LQ2C3-KMIDSWX-WFVF6XE-TPR2JT7-UJIQNQ6";
            addresses = [
              "tcp://10.100.10.10:22000"
              "dynamic"
            ];
          };
        };
        folders = {
          "dotfiles" = {
            path = "/home/${userSettings.username}/";
            devices = [ "unraid" ];
            id = "dotfiles";
          };
          "KeePass" = {
            path = "/home/${userSettings.username}/KeePass";
            devices = [ "unraid" ];
            id = "72iax-2g67s";
          };
          "Desktop" = {
            path = "/home/${userSettings.username}/Desktop";
            devices = [ "unraid" ];
            id = "b4w9b-c7epm";
          };
          "Documents" = {
            path = "/home/${userSettings.username}/Documents";
            devices = [ "unraid" ];
            id = "zmgjt-pjaqa";
          };
          "Pictures" = {
            path = "/home/${userSettings.username}/Pictures";
            devices = [ "unraid" ];
            id = "bnzvt-hpsu6";
          };
          "Videos" = {
            path = "/home/${userSettings.username}/Videos";
            devices = [ "unraid" ];
            id = "uzfcf-ijz7p";
          };
          "Scripts" = {
            path = "/home/${userSettings.username}/Scripts";
            devices = [ "unraid" ];
            id = "udqbf-4zpw3";
          };
          "Workspace" = {
            path = "/home/${userSettings.username}/Workspace";
            devices = [
              "unraid"
              "zvijer"
            ];
            id = "workspace-v2";
            rescanIntervalS = 86400; # the watcher picks up live changes
            # Receive-only until this laptop's old copy is checked for stale
            # files. Remove the line to sync laptop work back.
            type = "receiveonly";
          };
          "Claude Code" = {
            path = "/home/${userSettings.username}/.claude";
            devices = [ "unraid" ];
            id = "crwsq-yjurj";
          };
        };
      };
    };

    # YubiKey: touch-to-sudo ONLY. Login + lock screen still require password
    # so a forgotten key in the laptop cannot bypass session auth.
    services.udev.packages = [ pkgs.yubikey-personalization ];
    security.pam.u2f = {
      enable = true;
      settings.cue = true;
      control = "sufficient";
    };
    security.pam.services.sudo.u2fAuth = true;
    environment.systemPackages = [ pkgs.yubikey-manager ];

    # Remap Caps Lock to Space
    services.keyd = {
      enable = true;
      keyboards.default = {
        ids = [ "*" ];
        settings.main = {
          capslock = "leftshift";
        };
      };
    };

    # TeamViewer remote desktop service
    services.teamviewer.enable = true;

    # OBS Studio with plugins (system-level for proper integration)
    programs.obs-studio = {
      enable = true;
      enableVirtualCamera = true;
      plugins = with pkgs.obs-studio-plugins; [
        wlrobs
        obs-backgroundremoval
        obs-pipewire-audio-capture
        obs-composite-blur
      ];
    };

    # Enable Niri wayland compositor
    programs.niri = {
      enable = true;
    };

    # DankMaterialShell - system-level installation
    programs.dank-material-shell = {
      enable = true;

      # Systemd service disabled - DMS is spawned by Niri instead
      systemd = {
        enable = false;
      };

      # Core features
      # enableSystemMonitoring requires dgop package which is not available
      enableSystemMonitoring = false;
      enableVPN = true; # VPN management widget
      enableDynamicTheming = true; # Wallpaper-based theming (matugen)
      enableAudioWavelength = true; # Audio visualizer (cava)
      enableCalendarEvents = false; # Calendar integration (khal) - disabled: khal broken upstream
      # Note: enableClipboard, enableColorPicker, enableBrightnessControl, enableSystemSound
      # are now built-in to DMS and no longer need to be specified
    };

    # XDG Desktop Portal - following niri's recommended configuration
    xdg.portal = {
      enable = true;
      extraPortals = with pkgs; [
        xdg-desktop-portal-gnome
        xdg-desktop-portal-gtk
        xdg-desktop-portal-wlr
        kdePackages.xdg-desktop-portal-kde
      ];
      config.common = {
        default = [
          "gnome"
          "gtk"
        ];
        "org.freedesktop.impl.portal.Access" = [ "gtk" ];
        "org.freedesktop.impl.portal.Notification" = [ "gtk" ];
        "org.freedesktop.impl.portal.FileChooser" = [ "kde" ];
        # Secret Service handled by KeePassXC (not via portal)
      };
    };
  };
}
