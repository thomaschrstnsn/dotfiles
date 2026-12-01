{ symlinkJoin, makeWrapper, tack, gh }:

# tack queries the GitHub API for every github: pin; anonymously that is capped at
# 60 requests/hour, which a single `tack update` nearly exhausts (failures show up as
# "FAILED: auth"). Wrap it to export GH_TOKEN from the gh cli login, unless a token is
# already set. If gh is not logged in, tack runs anonymously as before.
symlinkJoin {
  name = "tack-${tack.version}";
  inherit (tack) version meta;
  paths = [ tack ];
  nativeBuildInputs = [ makeWrapper ];
  postBuild = ''
    wrapProgram $out/bin/tack \
      --run 'if [[ -z "''${GH_TOKEN:-}''${GITHUB_TOKEN:-}" ]]; then GH_TOKEN="$(${gh}/bin/gh auth token 2>/dev/null || true)"; [[ -n "$GH_TOKEN" ]] && export GH_TOKEN || unset GH_TOKEN; fi'
  '';
}
