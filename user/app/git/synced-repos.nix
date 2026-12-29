# For laptops that get ~/Workspace, including each repo's .git, through
# Syncthing. ZVIJER's worktree records (.git/worktrees) are not synced, so
# automatic cleanup here could delete objects that only a ZVIJER worktree still
# uses, and Syncthing would carry the deletion back. Cleanup runs on ZVIJER.
{
  programs.git.settings = {
    gc.auto = 0;
    gc.pruneExpire = "never";
    maintenance.auto = false;
  };
}
