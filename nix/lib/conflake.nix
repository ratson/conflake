{ inputs, lib' }:

let
  inherit (builtins)
    elem
    getAttr
    hasAttr
    isPath
    isString
    mapAttrs
    pathExists
    ;
  inherit (inputs.nixpkgs) lib;
  inherit (lib)
    attrNames
    evalModules
    filterAttrs
    flip
    genAttrs
    hasPrefix
    hasSuffix
    head
    last
    makeScope
    mapAttrsRecursive
    mergeAttrs
    mergeAttrsList
    mkIf
    mkMerge
    mkOption
    mkOptionDefault
    mkPackageOption
    optional
    optionalAttrs
    pipe
    removePrefix
    removeSuffix
    setDefaultModuleLocation
    ;
  inherit (lib.types)
    bool
    coercedTo
    deferredModuleWith
    functionTo
    lazyAttrsOf
    listOf
    nonEmptyStr
    nullOr
    package
    raw
    unspecified
    ;
  inherit (lib')
    collectPaths
    pickAttrs
    selectAttrs'
    transposeAttrs
    types
    ;

  collectTree =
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
      mkName =
        { name, ... }:
        pipe name [
          (removePrefix "+")
          (removeSuffix ".nix")
        ];
      mkDirValue =
        { depth, path, ... }@args:
        if depth > 1 && pathExists (path + /default.nix) then path + /default.nix else collectPaths args;
    };

  systemOptionsBase = {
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

    formatter = {
      type = package;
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

  currentFile = __curPos.file or ./conflake.nix;

  coreModule =
    {
      config,
      lib,
      options,
      specialArgs,
      ...
    }@toplevel:
    let
      config' = config;
      baseArgs = mergeAttrsList [
        config._module.args
        specialArgs
        {
          inherit config' lib;
          inherit (config) inputs tree;
        }
      ];

      fsOutputs = pipe config.dir [
        (flip removeAttrs config.systemKeys)
        (mapAttrsRecursive (
          p: f:
          let
            importArgs = baseArgs // {
              attrPath = p;
              filePath = f;
              name = last p;
            };
          in
          import f importArgs
        ))
      ];

      systemModule =
        {
          config,
          pkgs,
          specialArgs,
          system,
          ...
        }:
        let
          moduleArgs = baseArgs // {
            inputs' = selectAttrs' system baseArgs.inputs;
          };
          systemArgs = mergeAttrsList [
            config._module.args
            moduleArgs
            specialArgs
          ];

          fsSystemOutputs = pipe config'.dir [
            (pickAttrs config'.systemKeys)
            (mapAttrsRecursive (
              p: f:
              let
                p0 = head p;
                isPackage = elem p0 config'.packagesKeys;

                importArgs = mergeAttrsList [
                  systemArgs
                  {
                    attrPath = p;
                    filePath = f;
                    name = last p;
                  }
                ];
                f' = import f importArgs;
              in
              if isPackage then pkgs.callPackage f' { } else f'
            ))
          ];
        in
        {
          imports = [
            (setDefaultModuleLocation "<dir>/+<name>" { config = fsSystemOutputs; })
          ]
          ++ optional toplevel.options.outputs.isDefined (
            setDefaultModuleLocation "flake.nix#conflake.outputs" {
              config = pipe config'.outputs [
                (pickAttrs config'.systemKeys)
                (filterAttrs (_: hasAttr system))
                (mapAttrs (_: getAttr system))
              ];
            }
          );

          freeformType = lazyAttrsOf unspecified;

          options = pipe systemOptionsBase [
            (flip removeAttrs (optional (config'.formatter == null) "formatter"))
            (mapAttrs (_: mkOption))
            (flip mergeAttrs (
              optionalAttrs (isString config'.formatter) {
                formatter = mkPackageOption pkgs config'.formatter { };
              }
            ))
          ];

          config = {
            _module.args = moduleArgs;
          };
        };
    in
    {
      options = {
        dir = mkOption {
          type = pipe types.pathTree [
            (coercedTo types.path (root: collectTree { inherit root; }))
          ];
          default = { };
        };

        formatter = mkOption {
          type = pipe nonEmptyStr [
            nullOr
            (coercedTo bool (x: if x then "nixfmt-tree" else null))
          ];
          default = null;
        };

        inputs = mkOption {
          type = lazyAttrsOf raw;
        };

        outputs = mkOption {
          type = types.outputs;
        };

        perSystem = mkOption {
          type = deferredModuleWith {
            staticModules = [
              systemModule
            ];
          };
          default = { };
          apply =
            module: system: final: prev:
            pipe "perSystem" [
              (k: {
                modules = [
                  (setDefaultModuleLocation currentFile {
                    _module.args = {
                      pkgs = mkOptionDefault final;
                      pkgs' = mkOptionDefault prev;
                    };
                  })
                  (setDefaultModuleLocation currentFile module)
                ];
                class = "conflake.${k}";
                prefix = [
                  k
                  system
                ];
                specialArgs = { inherit system; };
              })
              evalModules
              (x: x.config)
            ];
        };

        pkgs = mkOption {
          type = pipe (lazyAttrsOf raw) [
            (coercedTo (functionTo (lazyAttrsOf raw)) (genAttrs config.systems))
          ];
          default = config.inputs.nixpkgs.legacyPackages;
        };

        systems = mkOption {
          type = types.systems;
          default = lib.systems.flakeExposed;
        };

        transform = mkOption {
          type = functionTo types.outputs;
          default = lib.id;
        };

        packagesKeys = mkOption {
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

        finalOutputs = mkOption {
          type = types.outputs;
          readOnly = true;
          apply = flip pipe [
            config.transform
          ];
        };

        packagesOverlay = mkOption {
          type = types.overlay;
          readOnly = true;
          default =
            final: prev:
            let
              x = config.perSystem prev.stdenv.hostPlatform.system final prev;
            in
            x.legacyPackages // x.packages;
        };

        systemOutputs = mkOption {
          type = lazyAttrsOf (lazyAttrsOf unspecified);
          readOnly = true;
          internal = true;
        };
      };

      config = {
        inputs.conflake = mkOptionDefault inputs.self;
        inputs.nixpkgs = mkOptionDefault inputs.nixpkgs;

        systemOutputs = pipe config.systems [
          (flip genAttrs (
            system:
            let
              pkgs = config.pkgs.${system};

              pkgs' = makeScope pkgs.newScope (
                flip pipe [
                  (scope: config.perSystem system (pkgs // scope) pkgs)
                  (
                    x:
                    mergeAttrsList [
                      x.legacyPackages
                      x.packages
                      { _outputs_ = x; }
                    ]
                  )
                ]
              );
            in
            filterAttrs (k: v: !(elem k config'.packagesKeys && v == { })) pkgs'._outputs_
          ))
          transposeAttrs
        ];

        finalOutputs = mkMerge [
          (mkIf options.outputs.isDefined (removeAttrs config.outputs config.systemKeys))
          fsOutputs
          config.systemOutputs
        ];
      };
    };

  mkConflake =
    module:
    evalModules {
      class = "conflake";
      modules = [
        (setDefaultModuleLocation currentFile coreModule)
        module
      ];
    };
in
{
  inherit collectTree mkConflake;

  __functor =
    _: dirOrModule:
    let
      wrap = setDefaultModuleLocation "flake.nix#conflake";
      f = flip pipe [
        wrap
        mkConflake
        (x: x.config.finalOutputs)
      ];
    in
    if isPath dirOrModule && lib.pathIsDirectory dirOrModule then
      module:
      f {
        imports = [ (wrap module) ];
        config.dir = dirOrModule;
      }
    else
      f dirOrModule;
}
