# Workspaces and app placement shared by the tiling window managers
# (tc.aerospace, tc.omniwm). Plain data, not a module.
{ lib }:

{
  # alt-<letter> switches to the workspace: every letter except hjkl (focus)
  # and asdf.
  letters = lib.stringToCharacters "BCEGIMNOPQRTUVWXYZ";

  # app bundle id -> workspace letter, applied to every new window of the app
  appWorkspaces = {
    # this rule works against mini-Arc popping up where ever you are working
    # "company.thebrowser.Browser" = "B";

    "com.microsoft.Outlook" = "C";
    "com.microsoft.teams2" = "C";

    "com.spotify.client" = "M";

    "com.webcatalog.juli.icloud-calendar" = "P";
    "com.apple.iCal" = "P";

    "com.todoist.mac.Todoist" = "P";

    # "com.mitchellh.ghostty" = "T";
  };
}
