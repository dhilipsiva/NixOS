# Latest stable CPython while Nixpkgs catches up. Keep its complete interpreter
# metadata/package scope consistent, not just the displayed version string.
{ pkgs }:

let
  release = (builtins.fromJSON (builtins.readFile ./releases.json)).python;
  parts = pkgs.lib.splitString "." release.version;
  major = builtins.elemAt parts 0;
  minor = builtins.elemAt parts 1;
  patch = builtins.elemAt parts 2;
  # Select the matching interpreter recipe when a new stable minor is released.
  interpreter = pkgs.${"python${major}${minor}"};
in
(interpreter.override {
  sourceVersion = {
    inherit major minor patch;
    suffix = "";
  };
  inherit (release) hash;
}).overrideAttrs
  (old: {
    # 3.15.2 moved the Unix MIME paths under a platform guard. Keep that upstream
    # fix and Nixpkgs' MIME database substitution with an updated patch context.
    patches =
      map
        (patch: if builtins.baseNameOf patch == "mimetypes.patch" then ./python-mimetypes.patch else patch)
        (
          builtins.filter (
            patch:
            # 3.15.3 no longer copies read-only source modes into new venvs.
            !(
              pkgs.lib.versionAtLeast release.version "3.15.3"
              && pkgs.lib.hasSuffix "virtualenv-permissions.patch" (toString patch)
            )
          ) old.patches
        );
  })
