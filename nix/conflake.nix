inputs:

let
  inherit (builtins)
    all
    attrValues
    elem
    getAttr
    hasAttr
    isAttrs
    intersectAttrs
    isPath
    length
    listToAttrs
    mapAttrs
    pathExists
    readDir
    ;
  inherit (inputs.nixpkgs) lib;
  inherit (lib)
    attrNames
    composeManyExtensions
    evalModules
    filterAttrs
    fix
    flip
    foldAttrs
    genAttrs
    getFiles
    getValues
    hasPrefix
    hasSuffix
    head
    isFunction
    makeScope
    mapAttrsRecursive
    mergeAttrs
    mkIf
    mkMerge
    mkOption
    mkOptionDefault
    mkOptionType
    nameValuePair
    optional
    pipe
    recursiveUpdate
    remove
    removePrefix
    removeSuffix
    setDefaultModuleLocation
    showFiles
    showOption
    ;

  inherit (lib.types)
    coercedTo
    deferredModule
    functionTo
    lazyAttrsOf
    listOf
    nonEmptyStr
    oneOf
    package
    raw
    submodule
    uniq
    unspecified
    ;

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

  systemOptionsBase = {
    formatter = {
      type = package;
    };

    apps = {
      type = types.packages;
      default = { };
    };

    checks = {
      type = types.packages;
      default = { };
    };

    devShells = {
      type = types.packages;
      default = { };
    };

    legacyPackages = {
      type = types.legacyPackages;
      default = { };
    };

    packages = {
      type = types.packages;
      default = { };
    };
  };

  types = fix (self: {
    legacyPackages = lazyAttrsOf (oneOf [
      package
      self.legacyPackages
    ]);

    outputs = submodule {
      freeformType = lazyAttrsOf self.outputsValue;

      options = mapAttrs (
        k: v:
        mkOption (
          v
          // {
            type = lazyAttrsOf v.type;
            default = { };
          }
        )
      ) systemOptionsBase;
    };

    outputsValue = mkOptionType {
      name = "outputsValue";
      description = "outputs value";
      descriptionClass = "noun";
      merge =
        loc: defs:
        if (length defs) == 1 then
          (head defs).value
        else if all isAttrs (getValues defs) then
          (lazyAttrsOf self.outputsValue).merge loc defs
        else
          throw "The option `${showOption loc}' has conflicting definitions in ${showFiles (getFiles defs)}";
    };

    overlay = mkOptionType {
      name = "overlay";
      description = "nixpkgs overlay";
      descriptionClass = "noun";
      check = isFunction;
      merge = _: defs: composeManyExtensions (getValues defs);
    };

    packages = lazyAttrsOf package;

    systems = pipe (uniq (listOf nonEmptyStr)) [
      (coercedTo package import)
    ];
  });

  coreModule =
    {
      config,
      lib,
      options,
      ...
    }:
    let
      inherit (lib) mkOption;
      inherit (config)
        flakePath
        inputs
        outputs
        systemKeys
        ;

      baseArgs = {
        inherit inputs;
        inherit (config) src;
        config' = config;
      }
      // config._module.args;

      index = collectIndex { root = config.src; };

      fsOutputs = pipe index [
        (flip removeAttrs (attrNames systemOptionsBase))
        (mapAttrsRecursive (
          p: f:
          let
            importArgs = baseArgs // {
              attrPath = p;
              filePath = f;
            };
          in
          import f importArgs
        ))
      ];

      mkSystemConfig =
        system: final: prev:
        let
          inherit (final) callPackage;
          inputs' = mapAttrs (_: selectAttr system) inputs;

          systemArgs = {
            inherit inputs' system;
            pkgs = final;
            pkgs' = prev;
          }
          // baseArgs;

          fsSystemOutputs = pipe index [
            (intersectAttrs systemOptionsBase)
            (mapAttrsRecursive (
              p: f:
              let
                p0 = head p;
                importArgs = {
                  attrPath = p;
                  filePath = f;
                }
                // systemArgs;
                f' = import f importArgs;
              in
              if elem p0 config.packageKeys then callPackage f' { } else f'
            ))
          ];

          systemModule = {
            freeformType = lazyAttrsOf unspecified;

            options = mapAttrs (k: mkOption) (
              recursiveUpdate systemOptionsBase {
                formatter.default = prev.nixfmt-tree;
              }
            );

            config._module.args = systemArgs;
          };

          result = evalModules {
            class = "conflake.system2.${system}";
            modules = [
              (setDefaultModuleLocation __curPos.file systemModule)
              (setDefaultModuleLocation "${config.src}/+<dir>" { config = fsSystemOutputs; })
              (setDefaultModuleLocation "${flakePath}#perSystem" config.perSystem)
            ]
            ++ optional options.outputs.isDefined (
              setDefaultModuleLocation "${flakePath}#outputs" {
                config = pipe outputs [
                  (intersectAttrs systemOptionsBase)
                  (filterAttrs (_: hasAttr system))
                  (mapAttrs (_: getAttr system))
                ];
              }
            );
          };
        in
        result.config;

      systemOutputs = pipe config.systems [
        (flip genAttrs (
          system:
          let
            pkgs = inputs.nixpkgs.legacyPackages.${system};

            pkgs' = makeScope pkgs.newScope (
              scope:
              let
                config = mkSystemConfig system (pkgs // scope) pkgs;
              in
              config.legacyPackages
              // config.packages
              // {
                _config_ = config;
              }
            );
          in
          pkgs'._config_
        ))
        transposeAttrs
      ];
    in
    {
      options = {
        inputs = mkOption {
          type = lazyAttrsOf raw;
        };

        src = mkOption {
          type = lib.types.path // {
            check = isPath;
          };
        };

        outputs = mkOption {
          type = types.outputs;
        };

        perSystem = mkOption {
          type = deferredModule;
          default = _: { };
        };

        systems = mkOption {
          type = types.systems;
          default = lib.systems.flakeExposed;
        };

        formatter = mkOption {
          type = lib.types.bool;
          default = true;
        };

        transform = mkOption {
          type = functionTo (lazyAttrsOf types.outputsValue);
          default = lib.id;
        };

        packageKeys = mkOption {
          type = listOf nonEmptyStr;
          default = pipe systemOptionsBase [
            (filterAttrs (_: v: v.type.name == "lazyAttrsOf"))
            attrNames
          ];
        };

        systemKeys = mkOption {
          type = listOf nonEmptyStr;
          default = attrNames systemOptionsBase;
        };

        flakePath = mkOption {
          type = lib.types.path;
          readOnly = true;
          default = "${config.inputs.self or config.src}/flake.nix";
        };

        finalOutputs = mkOption {
          type = types.outputs;
          readOnly = true;
          apply = flip pipe [
            (flip removeAttrs (optional (!config.formatter) "formatter"))
            config.transform
          ];
        };

        packagesOverlay = mkOption {
          type = types.overlay;
          readOnly = true;
          default =
            final: prev:
            let
              config = mkSystemConfig prev.stdenv.hostPlatform.system final prev;
            in
            config.legacyPackages // config.packages;
        };
      };

      config = {
        inputs.conflake = mkOptionDefault inputs.self;
        inputs.nixpkgs = mkOptionDefault inputs.nixpkgs;

        finalOutputs = mkMerge [
          (mkIf options.outputs.isDefined (removeAttrs outputs systemKeys))
          fsOutputs
          systemOutputs
        ];
      };
    };

  evalConflakeModule =
    module:
    evalModules {
      class = "conflake";
      modules = [
        (setDefaultModuleLocation __curPos.file coreModule)
        (
          { config, ... }:
          {
            imports = [
              (setDefaultModuleLocation config.flakePath module)
            ];
          }
        )
      ];
    };
in
{
  inherit
    collectIndex
    collectPaths
    evalConflakeModule
    selectAttr
    transposeAttrs
    types
    ;

  __functor = _: m: (evalConflakeModule m).config.finalOutputs;
}
