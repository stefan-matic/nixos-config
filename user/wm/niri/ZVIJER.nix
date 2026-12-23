{
  config,
  pkgs,
  lib,
  ...
}:

let
  # Import common Niri configuration builder
  common = import ./common.nix { inherit config pkgs lib; };

  # Stream Deck no longer in use. Flip to true to bring OpenDeck back.
  enableOpendeck = false;

  # ZVIJER-specific configuration
  niriConfig = common.mkNiriConfig {
    deviceType = "desktop";

    # ZVIJER has additional startup apps
    # opendeck runs as a managed systemd user service (see below) for a fast,
    # clean shutdown - its Wine winedevice.exe ignores SIGTERM and otherwise
    # blocks reboot for ~90s.
    extraStartupApps = [
      "steam-fix" # Use steam-fix instead of regular steam for ZVIJER
    ];

    # Dual monitor setup for 57" ultrawide + 34" secondary (stacked vertically)
    # Xiaomi centered on top of Odyssey for smooth vertical mouse transition
    outputConfig = ''
      // Display configuration for dual monitor setup
      // Xiaomi 34" Monitor (DP-2) - Secondary display centered on top
      // Logical size: 3440/1.30 = 2646x1108
      output "DP-2" {
        mode "3440x1440@144.000"
        scale 1.30
        position x=1749 y=0
      }

      // Samsung 57" Odyssey G95NC (DP-4) - Primary display at bottom
      // Logical size: 7680/1.25 = 6144x1728
      output "DP-4" {
        mode "7680x2160@240.000"
        variable-refresh-rate
        scale 1.25
        position x=0 y=1108
      }'';

    # Named workspaces for ZVIJER
    workspaceConfig = ''
      workspace "main" {
        // open-on-output "DP-4"
      }

      workspace "work" {
        // open-on-output "DP-4"
      }

      workspace "gaming" {
        // open-on-output "DP-4"
      }

      workspace "windows" {
        // open-on-output "DP-4"
      }'';

    # 3-column layout optimized for ultrawide
    defaultColumnWidth = "0.33";
    presetColumnWidths = [
      "0.25"
      "0.33"
      "0.5"
      "0.66"
      "0.75"
    ];

    # ZVIJER-specific window rules
    extraWindowRules = ''
      // KeePassXC - tiled window at 20% width on Xiaomi monitor
      window-rule {
        match app-id="org.keepassxc.KeePassXC"
        default-column-width { proportion 0.20; }
        open-on-output "DP-2"
      }

      window-rule {
        match app-id="com.yubico.yubioath"
        default-column-width { proportion 0.20; }
        open-on-output "DP-2"
      }

      window-rule {
        match app-id="AFFiNE"
        open-on-output "DP-2"
      }

      // Steam (uses XWayland via xwayland-satellite - run 'xwayland-restart' if it won't launch)
      window-rule {
        match at-startup=true app-id="steam"
        open-on-workspace "gaming"
      }

      // Gamescope (Diablo IV / wrapped games) - tiled, fixed 3072 logical px.
      //
      // gamescope negotiates ONE fixed nested surface size. If niri hands it a
      // window of any other size it renegotiates its Vulkan swapchain over and
      // over, which shows up as constant flicker. So the window geometry and
      // gamescope's -W/-H must match EXACTLY.
      //
      // DP-4 is scale 1.25, so 3072 logical = 3840 physical, matching
      // `gamescope -W 3840`. Borders are off because a 2px border would eat
      // into the surface and reintroduce the mismatch. Height is whatever the
      // column gets after DMS's bar + gaps; pass that physical height to
      // gamescope's -H (measure with `niri msg windows`).
      window-rule {
        match app-id="gamescope"
        default-column-width { fixed 3072; }
        border { off; }
        open-on-workspace "gaming"
      }

      // Moonlight Windows Docker
      window-rule {
        match app-id="com.moonlight_stream.Moonlight"
        open-on-workspace "windows"
      }
      window-rule {
        match app-id="xfreerdp"
        open-on-workspace "windows"
      }

      // Viber - tiled window at 20% width (will stack with Slack)
      window-rule {
        match at-startup=true app-id="ViberPC"
        default-column-width { proportion 0.20; }
        block-out-from "screencast"
      }

      // Slack - tiled window at 20% width (will stack with Viber)
      window-rule {
        match at-startup=true app-id="Slack"
        default-column-width { proportion 0.20; }
        open-on-workspace "work"
      }

      // Firefox
      window-rule {
        match at-startup=true app-id="firefox"
        open-on-workspace "work"
      }

      // Chrome - tiled window
      window-rule {
        match app-id="google-chrome"
        default-column-width { proportion 0.33; }
      }

      // MPV from yazi - floating window for video/GIF playback
      window-rule {
        match title="yazi-mpv"
        open-floating true
        default-column-width { fixed 960; }
        default-window-height { fixed 540; }
      }

      // Nautilus file manager - larger floating window (50% wider)
      window-rule {
        match app-id="org.gnome.Nautilus"
        open-floating true
        default-column-width { fixed 1335; }
        default-window-height { fixed 825; }
      }'';

    # ZVIJER-specific keybindings (multi-monitor navigation)
    extraKeybindings = ''
      // Focus monitors (vertical layout: Xiaomi on top, Odyssey on bottom)
      Mod+Ctrl+K { focus-monitor-up; }
      Mod+Ctrl+J { focus-monitor-down; }

      // Move to monitors
      Mod+Ctrl+Shift+K { move-column-to-monitor-up; }
      Mod+Ctrl+Shift+J { move-column-to-monitor-down; }

      // Mouse horizontal scrolling - Mod+Horizontal Scroll to navigate columns (one at a time)
      Mod+WheelScrollRight cooldown-ms=150 { focus-column-right; }
      Mod+WheelScrollLeft cooldown-ms=150 { focus-column-left; }

      // Mouse wheel for workspace navigation
      Mod+WheelScrollDown cooldown-ms=150{ focus-workspace-down; }
      Mod+WheelScrollUp cooldown-ms=150 { focus-workspace-up; }'';

    # No touchpad on desktop
    enableTouchpad = false;

    # NVIDIA: composite instead of direct scanout to stop XWayland games
    # (Diablo IV) freezing on workspace switch.
    disableDirectScanout = true;
  };

in
{
  # Niri configuration file for DMS integration (ZVIJER desktop)
  # DMS itself is installed at system-level in hosts/zvijer/configuration.nix
  # DMS will dynamically create and manage files in ~/.config/niri/dms/
  # https://github.com/YaLTeR/niri/wiki/Getting-Started

  home.file.".config/niri/config.kdl".text = niriConfig;

  # DMS Plugin Configurations
  home.file.".config/DankMaterialShell/plugins/NixMonitor/config.json".source =
    ../dms/dms-plugins/nixMonitor-config.json;

  # OpenDeck (Stream Deck) — ZVIJER-only (Stream Deck hardware lives here).
  home.packages = lib.mkIf enableOpendeck [ pkgs.opendeck ];

  # OpenDeck (Stream Deck) as a managed user service. Replaces the niri
  # spawn-at-startup so shutdown can SIGKILL its whole cgroup (Wine
  # winedevice.exe ignores SIGTERM) instead of waiting out the stop timeout.
  systemd.user.services.opendeck = lib.mkIf enableOpendeck {
    Unit = {
      Description = "OpenDeck (Stream Deck)";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = "${pkgs.opendeck}/bin/opendeck";
      Restart = "on-failure";
      TimeoutStopSec = 5;
      KillMode = "mixed"; # SIGKILL the whole cgroup, incl. winedevice.exe
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
