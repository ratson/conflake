lib:

let
  inherit (builtins)
    attrNames
    attrValues
    elem
    elemAt
    isPath
    length
    listToAttrs
    mapAttrs
    pathExists
    readDir
    typeOf
    ;
  inherit (lib)
    attrByPath
    foldAttrs
    genAttrs
    hasPrefix
    hasSuffix
    head
    intersectLists
    mapAttrs'
    mapAttrsRecursive
    mergeAttrs
    nameValuePair
    pipe
    recursiveUpdate
    remove
    removePrefix
    removeSuffix
    ;
  inherit (lib.asserts) assertMsg;
  inherit (lib.generators) toPretty;

  systemKeys = [
    "checks"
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

  selectAttr = attr: mapAttrs (_: v: v.${attr} or { });

  transposeAttrs =
    attrs:
    pipe attrs [
      (mapAttrs (k: mapAttrs (_: v: { ${k} = v; })))
      attrValues
      (foldAttrs mergeAttrs { })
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
          (depth == 1 && type == "directory" && hasPrefix "+" name)
          || (depth > 1 && (type == "directory" || (type == "regular" && hasSuffix ".nix" name)))
        );
      mkName = { name, ... }: removePrefix "+" (removeSuffix ".nix" name);
      mkDirValue =
        { depth, path, ... }@args:
        if depth > 1 && pathExists (path + /default.nix) then path + /default.nix else collectPaths args;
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
        else if isPath src then
          src
        else
          throw "`src` should be a path: not ${typeOf src}, e.g. `./.` or `./nix`";

      index' = collectIndex { inherit root; };

      index = mapAttrs' (
        k: v: nameValuePair k (if elem k systemKeys then genAttrs systems (_: v) else v)
      ) index';

      perSystem' = system: perSystem (mkSystemArgs inputs system);
      systemOutputs = transposeAttrs (genAttrs systems perSystem');

      fsOutputs = mapAttrsRecursive (
        p: f:
        let
          p0 = head p;
          args = {
            inherit inputs lib;
            attrPath = p;
            filePath = f;
          }
          // (attrByPath p { } loadArgs);
        in
        if elem p0 systemKeys then
          let
            system = elemAt p 1;
            systemArgs = args // (mkSystemArgs inputs system);
            inherit (systemArgs) pkgs;

            args' =
              systemArgs
              // (
                if loadArgs ? perSystem then
                  pipe systemArgs [
                    loadArgs.perSystem
                    (mapAttrs (_: v: { ${system} = v; }))
                    (attrByPath p { })
                  ]
                else
                  { }
              );
            f' = import f args';
          in
          if
            elem p0 [
              "devShells"
              "legacyPackages"
              "packages"
            ]
          then
            pkgs.callPackage f' { }
          else
            f'
        else
          import f args
      ) index;

      invalidSystemKeys = intersectLists (attrNames loadArgs) systemKeys;
    in
    assert assertMsg (length invalidSystemKeys == 0)
      "unexpected system dependent attrsets in `loaderArgs`: move these keys ${toPretty { } invalidSystemKeys} to under `loadArgs.perSystem`";
    recursiveUpdate (recursiveUpdate fsOutputs systemOutputs) outputs;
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
