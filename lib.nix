lib:

let
  inherit (builtins)
    attrNames
    attrValues
    length
    mapAttrs
    ;
  inherit (lib.asserts) assertMsg;
  inherit (lib.generators) toPretty;

  systemKeys = [
    "devShells"
    "formatter"
    "legacyPackages"
    "packages"
  ];

  collectPaths =
    {
      root,
      ignore ? _: false,
      mkName ? { name, ... }: name,
      mkDirValue ? collectPaths,
      # internal state
      depth ? 0,
      dir ? root,
      path ? root,
      name ? null,
      type ? null,
    }@args:
    lib.pipe path [
      builtins.readDir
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
          lib.nameValuePair (mkName args') (mkDirValue args')
        else if type == "regular" then
          lib.nameValuePair (mkName args') args'.path
        else
          null
      ))
      attrValues
      (lib.remove null)
      builtins.listToAttrs
    ];

  selectAttr = attr: mapAttrs (_: v: v.${attr} or { });

  transposeAttrs =
    attrs:
    lib.pipe attrs [
      (mapAttrs (k: mapAttrs (_: v: { ${k} = v; })))
      attrValues
      (lib.foldAttrs lib.mergeAttrs { })
    ];

  collectIndex =
    { root }:
    collectPaths {
      inherit root;
      ignore =
        {
          depth,
          name,
          type,
          ...
        }:
        !(
          (depth == 1 && type == "directory" && lib.hasPrefix "+" name)
          || (depth > 1 && (type == "directory" || (type == "regular" && lib.hasSuffix ".nix" name)))
        );
      mkName = { name, ... }: lib.removePrefix "+" (lib.removeSuffix ".nix" name);
      mkDirValue =
        { depth, path, ... }@args:
        if depth > 1 && builtins.pathExists (path + /default.nix) then
          path + /default.nix
        else
          collectPaths args;
    };

  mkSystemArgs =
    inputs: system:
    let
      pkgs = inputs.nixpkgs.legacyPackages.${system};
      inputs' = mapAttrs (_: selectAttr system) inputs;
    in
    {
      inherit
        inputs
        inputs'
        pkgs
        system
        ;
    };

  mkOutputs =
    {
      inputs,
      src ? null,
      systems ? lib.systems.flakeExposed,
      loadArgs ? { },
      perSystem ? _: { },
      outputs ? { },
    }:
    let
      root =
        if src == null then
          inputs.self or throw "unable to resolve `inputs.self` for `src`, please provide `src` for indexing"
        else if builtins.isPath src then
          src
        else
          throw "`src` should be a path: not ${builtins.typeOf src}, e.g. `./.` or `./nix`";

      index' = collectIndex { inherit root; };

      index = lib.mapAttrs' (
        k: v: lib.nameValuePair k (if builtins.elem k systemKeys then lib.genAttrs systems (_: v) else v)
      ) index';

      perSystem' = system: perSystem (mkSystemArgs inputs system);
      systemOutputs = transposeAttrs (lib.genAttrs systems perSystem');

      fsOutputs = lib.mapAttrsRecursive (
        p: f:
        let
          p0 = builtins.head p;
          args = (lib.attrByPath p null loadArgs);
        in
        if p0 == "lib" then
          if args == null then
            import f lib
          else if args == false then
            import f
          else
            import f args
        else if builtins.elem p0 systemKeys then
          let
            system = builtins.elemAt p 1;
            systemArgs = mkSystemArgs inputs system;
            inherit (systemArgs) pkgs;

            args' =
              if loadArgs ? perSystem then
                lib.pipe systemArgs [
                  (lib.mergeAttrs {
                    path = p;
                    file = f;
                  })
                  loadArgs.perSystem
                  (mapAttrs (_: v: { ${system} = v; }))
                  (lib.attrByPath p null)
                ]
              else
                null;
          in
          if
            builtins.elem p0 [
              "devShells"
              "legacyPackages"
              "packages"
            ]
          then
            pkgs.callPackage f (if args' == null then { } else args')
          else
            f
        else if lib.hasSuffix "Configurations" p0 then
          import f (
            {
              inherit inputs;
              hostname = lib.last p;
            }
            // (if args == null then { } else args)
          )
        else if args != null then
          import f args
        else
          f
      ) index;

      invalidSystemKeys = lib.intersectLists (attrNames loadArgs) systemKeys;
    in
    assert assertMsg (length invalidSystemKeys == 0)
      "unexpected system dependent attrsets in `loaderArgs`: move these keys ${toPretty { } invalidSystemKeys} to under `loadArgs.perSystem`";
    lib.recursiveUpdate (lib.recursiveUpdate fsOutputs systemOutputs) outputs;
in
{
  inherit
    collectIndex
    collectPaths
    selectAttr
    mkOutputs
    mkSystemArgs
    transposeAttrs
    ;

  __functor = _: mkOutputs;
}
