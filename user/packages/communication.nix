{ pkgs, ... }:

{
  # Communication and collaboration apps

  home.packages = with pkgs; [
    # Chat & Messaging
    # Enable PipeWire screen capture for Slack (fixes frozen screen sharing under Wayland)
    (symlinkJoin {
      name = "slack";
      paths = [ unstable.slack ];
      buildInputs = [ makeWrapper ];
      postBuild = ''
        wrapProgram $out/bin/slack \
          --add-flags "--enable-features=UseOzonePlatform,WebRTCPipeWireCapturer" \
          --add-flags "--ozone-platform=wayland" \
          --add-flags "--disable-gpu-compositing"
      '';
    })
    discord
    element-desktop
    # Remote Desktop
    remmina
    # Was pinned to stable 1.4.3 to dodge the 1.4.6 wezterm-vendor FOD bug.
    # Stable's cargo-auditable 0.6.5 now panics under rustc 1.91.1, so back to
    # unstable: 1.4.9 vendor fetches clean and cargo-auditable 0.7.5 is fixed.
    rustdesk

    thunderbird
  ];
}
