# Google Chrome for all client hosts.
#
# Firefox counterpart: user/app/firefox.nix. Chrome lives at system level
# because its policies (forced extensions, settings) can only be set in
# /etc/opt/chrome, via the NixOS `programs.chromium` options. That module
# writes policy files only; it also applies them to Chromium and Brave.
{ pkgs, ... }:

{
  environment.systemPackages = [
    (pkgs.unstable.google-chrome.override {
      commandLineArgs = [ "--disable-print-preview" ]; # System print dialog
    })
  ];
}
