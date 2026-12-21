{
  config,
  pkgs,
  lib,
  ...
}:

let
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;

  # Wifi: signal strength only (bars + dBm). Picks first wlan interface.
  wifiStatus = pkgs.writeShellScript "tmux-wifi-status" ''
    iface=$(${pkgs.iproute2}/bin/ip -o link show | ${pkgs.gawk}/bin/awk -F': ' '/wl[a-z]+[0-9]+/ {print $2; exit}')
    [ -z "$iface" ] && exit 0
    link=$(${pkgs.iw}/bin/iw dev "$iface" link 2>/dev/null)
    case "$link" in
      *"Not connected"*|"") echo " 󰖪 down "; exit 0 ;;
    esac
    signal=$(echo "$link" | ${pkgs.gawk}/bin/awk '/signal:/ {print $2; exit}')
    [ -z "$signal" ] && exit 0
    bars="▁"
    case 1 in
      $(( signal >= -50 ))) bars="▁▃▅▇" ;;
      $(( signal >= -60 ))) bars="▁▃▅" ;;
      $(( signal >= -70 ))) bars="▁▃" ;;
    esac
    printf "  %s %sdBm " "$bars" "$signal"
  '';

  # CPU usage percent (avg over 1s sample of /proc/stat).
  cpuStatus = pkgs.writeShellScript "tmux-cpu-status" ''
    read -r _ u1 n1 s1 i1 _ < /proc/stat
    t1=$((u1 + n1 + s1 + i1))
    sleep 1
    read -r _ u2 n2 s2 i2 _ < /proc/stat
    t2=$((u2 + n2 + s2 + i2))
    idle=$((i2 - i1))
    total=$((t2 - t1))
    [ "$total" -eq 0 ] && exit 0
    pct=$(( ( (total - idle) * 100 ) / total ))
    printf "  %d%% " "$pct"
  '';

  # RAM used percent from /proc/meminfo.
  ramStatus = pkgs.writeShellScript "tmux-ram-status" ''
    ${pkgs.gawk}/bin/awk '
      /^MemTotal:/  {t=$2}
      /^MemAvailable:/ {a=$2}
      END {if (t>0) printf "  %d%% ", (t-a)*100/t}
    ' /proc/meminfo
  '';

  # CPU package temperature (Celsius) from thermal_zone0 (acpitz on T14).
  tempStatus = pkgs.writeShellScript "tmux-temp-status" ''
    f=/sys/class/thermal/thermal_zone0/temp
    [ -r "$f" ] || exit 0
    ${pkgs.gawk}/bin/awk '{printf "  %.0f°C ", $1/1000}' "$f"
  '';

  # VPN indicator: lists active tun/wg interfaces (e.g. wg0, tun0, tailscale0).
  vpnStatus = pkgs.writeShellScript "tmux-vpn-status" ''
    active=$(${pkgs.iproute2}/bin/ip -o link show up | ${pkgs.gawk}/bin/awk -F': ' '/(tun|wg|tailscale|nordlynx|utun)[0-9]*:/ {print $2}' | ${pkgs.coreutils}/bin/paste -sd, -)
    [ -z "$active" ] && exit 0
    printf " 󰦝 %s " "$active"
  '';

  # Battery percent + charging state. Reads /sys, no acpi dependency.
  batteryStatus = pkgs.writeShellScript "tmux-battery-status" ''
    bat=$(${pkgs.coreutils}/bin/ls -d /sys/class/power_supply/BAT* 2>/dev/null | ${pkgs.coreutils}/bin/head -1)
    [ -z "$bat" ] && exit 0
    cap=$(${pkgs.coreutils}/bin/cat "$bat/capacity" 2>/dev/null)
    status=$(${pkgs.coreutils}/bin/cat "$bat/status" 2>/dev/null)
    case "$status" in
      Charging|Full) icon="󰂄" ;;
      Discharging)
        if [ "$cap" -ge 90 ]; then icon="󰁹"
        elif [ "$cap" -ge 70 ]; then icon="󰂀"
        elif [ "$cap" -ge 50 ]; then icon="󰁾"
        elif [ "$cap" -ge 30 ]; then icon="󰁼"
        elif [ "$cap" -ge 15 ]; then icon="󰁺"
        else icon="󰂃"
        fi
        ;;
      *) icon="󰁽" ;;
    esac
    printf " %s %s%% " "$icon" "$cap"
  '';

  # === Darwin equivalents ===
  # macOS has no procfs/sysfs and no iproute2, so each segment is reimplemented
  # against sysctl / vm_stat / pmset / networksetup. These use absolute paths
  # because the tools ship with the OS, not with nixpkgs.
  # Only referenced when isDarwin, so the linux scripts above never evaluate
  # their linux-only dependencies (iw, iproute2) on darwin.

  # Wifi: SSID when available, else link state. macOS 14+ gates SSID lookup
  # behind Location Services, so fall back to ifconfig link status.
  darwinWifiStatus = pkgs.writeShellScript "tmux-wifi-status" ''
    dev=$(/usr/sbin/networksetup -listallhardwareports 2>/dev/null \
      | ${pkgs.gawk}/bin/awk '/Hardware Port: Wi-Fi/ {getline; print $2; exit}')
    [ -z "$dev" ] && exit 0
    ssid=$(/usr/sbin/networksetup -getairportnetwork "$dev" 2>/dev/null \
      | ${pkgs.gnused}/bin/sed -n 's/^Current Wi-Fi Network: //p')
    if [ -n "$ssid" ]; then
      printf "  %s " "$ssid"
    elif /sbin/ifconfig "$dev" 2>/dev/null | ${pkgs.gnugrep}/bin/grep -q "status: active"; then
      printf "  up "
    else
      printf " 󰖪 down "
    fi
  '';

  # CPU usage percent: sum of per-process %cpu normalised by core count.
  # Instant, unlike `top -l 1` which blocks for ~1s on every status refresh.
  darwinCpuStatus = pkgs.writeShellScript "tmux-cpu-status" ''
    ncpu=$(/usr/sbin/sysctl -n hw.ncpu 2>/dev/null)
    [ -z "$ncpu" ] && exit 0
    /bin/ps -A -o %cpu= | ${pkgs.gawk}/bin/awk -v n="$ncpu" '
      {s += $1}
      END {if (n > 0) printf "  %d%% ", s / n}
    '
  '';

  # RAM used percent. Mirrors MemAvailable as free + inactive + speculative.
  darwinRamStatus = pkgs.writeShellScript "tmux-ram-status" ''
    total=$(/usr/sbin/sysctl -n hw.memsize 2>/dev/null)
    psize=$(/usr/sbin/sysctl -n hw.pagesize 2>/dev/null)
    [ -z "$total" ] || [ -z "$psize" ] && exit 0
    /usr/bin/vm_stat | ${pkgs.gawk}/bin/awk -v ps="$psize" -v total="$total" '
      /^Pages free:/        {gsub(/\./, "", $3); free  = $3}
      /^Pages inactive:/    {gsub(/\./, "", $3); inact = $3}
      /^Pages speculative:/ {gsub(/\./, "", $3); spec  = $3}
      END {
        avail = (free + inact + spec) * ps
        if (total > 0) printf "  %d%% ", (total - avail) * 100 / total
      }
    '
  '';

  # VPN indicator: tunnel interfaces carrying an IPv4 address. macOS always
  # has utun0-3 up for iCloud/Handoff, but those are IPv6-only — filtering on
  # `inet ` keeps them out so only real tunnels (tailscale, wg) show.
  darwinVpnStatus = pkgs.writeShellScript "tmux-vpn-status" ''
    active=$(/sbin/ifconfig 2>/dev/null | ${pkgs.gawk}/bin/awk '
      /^[a-z0-9]+:/ {
        iface = substr($1, 1, length($1) - 1)
        want = (iface ~ /^(utun|ipsec|tun|wg|tap)/)
        next
      }
      want && /^[[:space:]]*inet / {print iface; want = 0}
    ' | ${pkgs.coreutils}/bin/paste -sd, -)
    [ -z "$active" ] && exit 0
    printf " 󰦝 %s " "$active"
  '';

  # Battery percent + charging state from pmset.
  darwinBatteryStatus = pkgs.writeShellScript "tmux-battery-status" ''
    out=$(/usr/bin/pmset -g batt 2>/dev/null)
    case "$out" in
      *InternalBattery*) ;;
      *) exit 0 ;;
    esac
    cap=$(printf '%s' "$out" | ${pkgs.gawk}/bin/awk -F'; ' '/InternalBattery/ {print $1; exit}' \
      | ${pkgs.gnused}/bin/sed -n 's/.*[^0-9]\([0-9]\{1,3\}\)%.*/\1/p')
    [ -z "$cap" ] && exit 0
    state=$(printf '%s' "$out" | ${pkgs.gawk}/bin/awk -F'; ' '/InternalBattery/ {print $2; exit}')
    case "$state" in
      discharging)
        if   [ "$cap" -ge 90 ]; then icon="󰁹"
        elif [ "$cap" -ge 70 ]; then icon="󰂀"
        elif [ "$cap" -ge 50 ]; then icon="󰁾"
        elif [ "$cap" -ge 30 ]; then icon="󰁼"
        elif [ "$cap" -ge 15 ]; then icon="󰁺"
        else icon="󰂃"
        fi
        ;;
      *charging*|*charged*|AC*) icon="󰂄" ;;
      *) icon="󰁽" ;;
    esac
    printf " %s %s%% " "$icon" "$cap"
  '';

  # Per-platform segment selection. No CPU temperature on darwin: Apple
  # Silicon only exposes it through `powermetrics`, which requires root.
  status = {
    wifi = if isDarwin then darwinWifiStatus else wifiStatus;
    cpu = if isDarwin then darwinCpuStatus else cpuStatus;
    ram = if isDarwin then darwinRamStatus else ramStatus;
    vpn = if isDarwin then darwinVpnStatus else vpnStatus;
    battery = if isDarwin then darwinBatteryStatus else batteryStatus;
  };

  # Clipboard bridge for copy-mode yanks.
  copyCommand = if isDarwin then "pbcopy" else "wl-copy";
in

{
  # Darwin: give the tmux server a nix-aware PATH before any plugin runs.
  # Ghostty starts tmux through `login ... /bin/bash --noprofile`, so the
  # server inherits only /usr/bin:/bin:/usr/sbin:/sbin. Plugin scripts
  # (`#!/usr/bin/env bash`) then get macOS bash 3.2 and cannot find `tmux`,
  # so dracula silently fails: no theme, plain green bar, and no highlight
  # on the current window. Order 600 sits after home-manager's base config
  # (mkBefore = 500) and before the plugin run-shell lines (default 1000).
  xdg.configFile."tmux/tmux.conf".text = lib.mkIf isDarwin (
    lib.mkOrder 600 ''
      set-environment -g PATH "/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    ''
  );

  programs.tmux = {
    enable = true;

    # Use 256 colors and true color support
    terminal = "tmux-256color";

    # Start window/pane numbering at 1 (easier to reach on keyboard)
    baseIndex = 1;

    # Increase scrollback buffer
    historyLimit = 50000;

    # Enable mouse support (scrolling, pane selection, resizing)
    mouse = true;

    # Use vi-style keybindings in copy mode
    keyMode = "vi";

    # Reduce escape time for faster response (important for vim users)
    escapeTime = 10;

    # Aggressive resize - resize to smallest client actually viewing
    aggressiveResize = true;

    # Focus events for vim/neovim autoread
    focusEvents = true;

    # Sensible prefix - Ctrl+a is easier than Ctrl+b
    prefix = "C-a";

    plugins = with pkgs.tmuxPlugins; [
      # Session persistence - saves/restores sessions across restarts
      {
        plugin = resurrect;
        extraConfig = ''
          # Restore vim/neovim sessions
          set -g @resurrect-strategy-vim 'session'
          set -g @resurrect-strategy-nvim 'session'

          # Restore pane contents
          set -g @resurrect-capture-pane-contents 'on'
        '';
      }

      # Automatic saving/restoring (builds on resurrect)
      {
        plugin = continuum;
        extraConfig = ''
          # Auto-save every 15 minutes
          set -g @continuum-save-interval '15'

          # Do NOT auto-restore on server start — was resurrecting stale
          # sessions on every fresh server (kill-server + ghostty respawn loop).
          # Manual restore still available via prefix + Ctrl-r.
          set -g @continuum-restore 'off'

          # Show continuum status in status bar
          set -g @continuum-status 'on'
        '';
      }

      # Better pane navigation with vim-style keys
      vim-tmux-navigator

      # Dracula theme — colors + session icon on status-left only.
      # status-right is fully custom (see extraConfig) so we get exact layout.
      {
        plugin = dracula;
        extraConfig = ''
          set -g @dracula-show-powerline true
          set -g @dracula-plugins ""
          set -g @dracula-show-left-icon session
          set -g @dracula-show-flags true
          set -g @dracula-refresh-rate 5
        '';
      }

      # Floating scratch terminal (C-a p to toggle, C-a P for menu)
      {
        plugin = tmux-floax;
        extraConfig = ''
          set -g @floax-width '80%'
          set -g @floax-height '80%'
          set -g @floax-border-color 'magenta'
          set -g @floax-text-color 'blue'
          set -g @floax-change-path 'true'
        '';
      }

      # Easy copy to system clipboard
      yank
    ];

    extraConfig = ''
      # Enable true color support
      set -ga terminal-overrides ",*256col*:Tc"
      set -ga terminal-overrides ",ghostty:Tc"

      # Claude Code compatibility: allow OSC passthrough, extended keys
      # (Shift+Enter, Ctrl+modifiers), and advertise extkeys to inner apps.
      # "all" (not "on") also passes through from hidden panes; Codex
      # requires it for inline image previews.
      set -g allow-passthrough all
      set -s extended-keys on
      set -as terminal-features 'xterm*:extkeys'

      # Pane border titles - shows label above each pane
      set -g pane-border-status top
      set -g pane-border-format ' #{?pane_active,#[fg=magenta]●,○} #{pane_index} #[fg=cyan]#{?#{==:#{pane_title},#H},,#{pane_title}} '

      # === Make pane borders stand out ===
      # Heavy box-drawing glyphs instead of thin single lines.
      set -g pane-border-lines heavy
      # Arrows on the active border + colored edges so the split is obvious.
      set -g pane-border-indicators both
      # Muted border for inactive panes, bright pink for the active one.
      set -g pane-border-style 'fg=#6272a4'
      set -g pane-active-border-style 'fg=#ff79c6,bold'

      # Rename pane: prefix + T  → prompt
      bind T command-prompt -p "Pane title:" "select-pane -T '%%'"

      # Rename pane: double-click on pane border
      bind -n DoubleClick1Border command-prompt -p "Pane title:" "select-pane -t= -T '%%'"

      # Mouse scroll - 3 lines at a time instead of half page
      bind -T copy-mode-vi WheelUpPane send-keys -X -N 1 scroll-up
      bind -T copy-mode-vi WheelDownPane send-keys -X -N 1 scroll-down

      # Right-click: always show the tmux pane menu in Claude Code panes.
      # Claude enables mouse reporting, so the stock binding forwards the
      # click to it (which pastes). Other mouse apps keep the stock behaviour.
      # Menu is the tmux default (separators written as "" to stay Nix-safe).
      bind -n MouseDown3Pane if -F -t= "#{&&:#{!=:#{pane_current_command},claude},#{||:#{mouse_any_flag},#{&&:#{pane_in_mode},#{?#{m/r:(copy|view)-mode,#{pane_mode}},0,1}}}}" { select-pane -t= ; send -M } { display-menu -T "#[align=centre]#{pane_index} (#{pane_id})" -t= -x M -y M "#{?#{m/r:(copy|view)-mode,#{pane_mode}},Go To Top,}" < { send -X history-top } "#{?#{m/r:(copy|view)-mode,#{pane_mode}},Go To Bottom,}" > { send -X history-bottom } "" "#{?#{&&:#{buffer_size},#{!:#{pane_in_mode}}},Paste #[underscore]#{=/9/...:buffer_sample},}" p { paste-buffer } "" "#{?mouse_word,Search For #[underscore]#{=/9/...:mouse_word},}" C-r { if -F "#{?#{m/r:(copy|view)-mode,#{pane_mode}},0,1}" "copy-mode -t=" ; send -X -t= search-backward -- "#{q:mouse_word}" } "#{?mouse_word,Type #[underscore]#{=/9/...:mouse_word},}" C-y { copy-mode -q ; send -l "#{q:mouse_word}" } "#{?mouse_word,Copy #[underscore]#{=/9/...:mouse_word},}" c { copy-mode -q ; set-buffer "#{q:mouse_word}" } "#{?mouse_line,Copy Line,}" l { copy-mode -q ; set-buffer "#{q:mouse_line}" } "" "#{?mouse_hyperlink,Type #[underscore]#{=/9/...:mouse_hyperlink},}" C-h { copy-mode -q ; send -l "#{q:mouse_hyperlink}" } "#{?mouse_hyperlink,Copy #[underscore]#{=/9/...:mouse_hyperlink},}" h { copy-mode -q ; set-buffer "#{q:mouse_hyperlink}" } "" "#{?#{!:#{pane_floating_flag}},Horizontal Split,}" h { split-window -h } "#{?#{!:#{pane_floating_flag}},Vertical Split,}" v { split-window -v } "" "#{?#{&&:#{!:#{pane_floating_flag}},#{>:#{window_panes},1}},Swap Up,}" u { swap-pane -U } "#{?#{&&:#{!:#{pane_floating_flag}},#{>:#{window_panes},1}},Swap Down,}" d { swap-pane -D } "#{?pane_marked_set,,-}Swap Marked" s { swap-pane } "" Kill X { kill-pane } Respawn R { respawn-pane -k } "#{?pane_marked,Unmark,Mark}" m { select-pane -m } "#{?#{>:#{window_panes},1},,-}#{?window_zoomed_flag,Unzoom,Zoom}" z { resize-pane -Z } }

      # Better split keybindings (more intuitive)
      bind | split-window -h -c "#{pane_current_path}"
      bind - split-window -v -c "#{pane_current_path}"

      # New window in current path
      bind c new-window -c "#{pane_current_path}"

      # Merge windows: pull a pane from another window into this one.
      # prefix + j → prompt for source window number, joins it side-by-side.
      bind j command-prompt -p "join pane from window:" "join-pane -h -s '%%'"
      # prefix + J → same but stacked vertically.
      bind J command-prompt -p "join pane from window:" "join-pane -v -s '%%'"
      # Visual picker alternative: prefix + g → grab a pane, then join it.
      bind g choose-tree -Zw "join-pane -h -s '%%'"

      # Easy config reload
      bind r source-file ~/.config/tmux/tmux.conf \; display "Config reloaded!"

      # Switch panes with Alt+arrow (no prefix needed)
      bind -n M-Left select-pane -L
      bind -n M-Right select-pane -R
      bind -n M-Up select-pane -U
      bind -n M-Down select-pane -D

      # Resize panes with Ctrl+Alt+arrow
      bind -n C-M-Left resize-pane -L 5
      bind -n C-M-Right resize-pane -R 5
      bind -n C-M-Up resize-pane -U 5
      bind -n C-M-Down resize-pane -D 5

      # Quick session switching
      bind s choose-tree -sZ

      # Workspace launcher (C-a w) — creates or switches to openvpn dev session
      bind w if-shell 'tmux has-session -t openvpn 2>/dev/null' 'switch-client -t openvpn' 'new-session -d -s openvpn -n code -c ~/Workspace/openvpn ; split-window -t openvpn:code -v -l 35% -c ~/Workspace/openvpn ; send-keys -t openvpn:code.1 "nvim ." C-m ; send-keys -t openvpn:code.2 "claude" C-m ; select-pane -t openvpn:code.1 ; new-window -t openvpn -n shell -c ~/Workspace/openvpn ; split-window -t openvpn:shell -v -l 30% -c ~/Workspace/openvpn ; select-pane -t openvpn:shell.1 ; new-window -t openvpn -n git -c ~/Workspace/openvpn ; select-window -t openvpn:code ; switch-client -t openvpn'

      # vi-style copy mode bindings
      bind -T copy-mode-vi v send -X begin-selection
      bind -T copy-mode-vi y send -X copy-selection-and-cancel

      # Don't exit copy mode on mouse release
      unbind -T copy-mode-vi MouseDragEnd1Pane

      # Renumber windows when one is closed
      set -g renumber-windows on

      # Activity monitoring
      setw -g monitor-activity on
      set -g visual-activity off

      # Faster command sequences
      set -s repeat-time 500

      # Display pane numbers longer
      set -g display-panes-time 2000

      # === Fixes for terminal passthrough ===

      # Unbind vim-tmux-navigator's C-k and C-u so nano/other apps can use them
      # (Use Alt+arrows for pane navigation instead)
      unbind -n C-k
      unbind -n C-u

      # Copy to system clipboard with Ctrl+Shift+C (in copy mode)
      bind -T copy-mode-vi C-C send -X copy-pipe-and-cancel "${copyCommand}"

      # Also allow mouse selection to copy to clipboard
      bind -T copy-mode-vi MouseDragEnd1Pane send -X copy-pipe-and-cancel "${copyCommand}"

      # === SSH hostname in window title ===
      # Automatically rename window to SSH hostname when connecting
      # The pane title is set by the shell/SSH, we just need to use it
      set -g automatic-rename on
      set -g automatic-rename-format '#{?#{==:#{pane_current_command},ssh},#{pane_title},#{pane_current_command}}'

      # Allow programs (like SSH) to set the window title
      set -g allow-rename on
      set -g set-titles on
      set -g set-titles-string '#S:#I #W - #{pane_title}'

      # === Status bar ===
      # Dracula sets colors; we own the segment layout.
      # status-left:  [session-icon] vpn wifi-signal
      # status-right: temp cpu ram battery  Tue 12 May 14:30
      set -g status-left-length 200
      set -g status-right-length 200
      set -ag status-left '#[fg=cyan]#(${status.vpn})#[fg=green]#(${status.wifi})#[default]'
      set -g status-right '${
        lib.optionalString (!isDarwin) "#[fg=magenta]#(${tempStatus})"
      }#[fg=blue]#(${status.cpu})#[fg=yellow]#(${status.ram})#[fg=green]#(${status.battery})#[fg=white,bold] %a %d %b %H:%M '

      # === Eye candy on new session ===
      # Shows random ASCII art when a NEW session is created (not on attach)
      # Calls the eye-candy function defined in sh.nix
      set-hook -g session-created 'send-keys "eye-candy" Enter'
    '';
  };
}
