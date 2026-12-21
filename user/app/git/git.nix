{
  config,
  pkgs,
  userSettings,
  ...
}:

{
  home.packages = [ pkgs.git ];
  programs.git.enable = true;
  programs.git.settings.user.name = userSettings.name;
  programs.git.settings.user.email = userSettings.email;
  programs.git.settings = {
    init.defaultBranch = "main";
  };
  # Dotfiles commits always use the personal identity, even on work machines
  # whose global email is a work address (macbook: OpenVPN).
  programs.git.includes = [
    {
      condition = "gitdir:~/.dotfiles/";
      contents.user.email = "stefanmatic94@gmail.com";
    }
  ];
  programs.git.signing.format = "openpgp";
}
