{ lib, ... }:

let
  inherit (builtins)
    attrValues
    listToAttrs
    mapAttrs
    readDir
    ;
  inherit (lib)
    fix
    nameValuePair
    pipe
    remove
    ;
in
fix (self: {
  collectPaths =
    {
      root,
      ignore ? _: false,
      mkName ? { name, ... }: name,
      mkDirValue ? self.collectPaths,
      # internal state
      depth ? 0,
      dir ? root,
      path ? root,
      name ? null,
      type ? null,
    }@args:
    pipe path [
      readDir
      (mapAttrs (
        name: type:
        let
          args' = args // {
            inherit name type;
            depth = depth + 1;
            dir = path;
            path = path + /${name};
          };
          isIgnored = ignore args';
        in
        if isIgnored then
          null
        else if type == "directory" then
          nameValuePair (mkName args') (mkDirValue args')
        else if type == "regular" then
          nameValuePair (mkName args') args'.path
        else
          null
      ))
      attrValues
      (remove null)
      listToAttrs
    ];
})
