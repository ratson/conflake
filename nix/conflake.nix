inputs:

let
  inherit (builtins)
    all
    attrValues
    elem
    getAttr
    hasAttr
    isAttrs
    isPath
    isString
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
    last
    makeScope
    mapAttrsRecursive
    mergeAttrs
    mergeAttrsList
    mkIf
    mkMerge
    mkOption
    mkOptionDefault
    mkOptionType
    mkPackageOption
    nameValuePair
    optional
    optionalAttrs
    pipe
    remove
    removePrefix
    removeSuffix
    setDefaultModuleLocation
    showFiles
    showOption
    ;

  inherit (lib.types)
    bool
    coercedTo
    deferredModuleWith
    either
    functionTo
    lazyAttrsOf
    listOf
    nonEmptyStr
    nullOr
    oneOf
    package
    raw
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

  pickAttrs = names: filterAttrs (k: _: elem k names);

  selectAttrs = name: mapAttrs (_: v: v.${name} or { });

  selectAttrs' = name: mapAttrs (_: selectAttrs name);

  transposeAttrs = flip pipe [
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

    outputs = lazyAttrsOf self.outputsValue;

    outputsValue = mkOptionType {
      name = "outputsValue";
      description = "outputs attribute value";
      descriptionClass = "noun";
      merge =
        loc: defs:
        if (length defs) == 1 then
          (head defs).value
        else if all isAttrs (getValues defs) then
          (lazyAttrsOf self.outputsValue).merge loc defs
        else
          throw "The option `${showOption loc}` has conflicting definitions in ${showFiles (getFiles defs)}";
    };

    overlay = mkOptionType {
      name = "overlay";
      description = "nixpkgs overlay (a function that takes `final` and `prev` and returns an attribute set)";
      descriptionClass = "noun";
      check = isFunction;
      merge = _: defs: composeManyExtensions (getValues defs);
    };

    packages = lazyAttrsOf package;

    path = lib.types.path // {
      check = isPath;
    };

    pathTree = lazyAttrsOf (either self.path self.pathTree);

    systems = pipe (uniq (listOf nonEmptyStr)) [
      (coercedTo package import)
    ];
  });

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
          inherit config';
          inherit (config) inputs src;
        }
      ];

      fsOutputs = pipe config.index [
        (flip removeAttrs config.systemKeys)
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

          fsSystemOutputs = pipe config'.index [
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
                  }
                  (optionalAttrs isPackage { pname = last p; })
                ];
                f' = import f importArgs;
              in
              if isPackage then pkgs.callPackage f' { } else f'
            ))
          ];
        in
        {
          imports = [
            (setDefaultModuleLocation "${config'.src}/+<dir>" { config = fsSystemOutputs; })
          ]
          ++ optional toplevel.options.outputs.isDefined (
            setDefaultModuleLocation "${config'.src}#flake.outputs" {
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
        inputs = mkOption {
          type = lazyAttrsOf raw;
        };

        src = mkOption {
          type = types.path;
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

        systems = mkOption {
          type = types.systems;
          default = lib.systems.flakeExposed;
        };

        formatter = mkOption {
          type = pipe nonEmptyStr [
            nullOr
            (coercedTo bool (x: if x then "nixfmt-tree" else null))
          ];
          default = null;
        };

        index = mkOption {
          type = types.pathTree;
          default = collectIndex { root = config.src; };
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
              pkgs = config.inputs.nixpkgs.legacyPackages.${system};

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
  inherit
    collectIndex
    collectPaths
    mkConflake
    selectAttrs
    selectAttrs'
    transposeAttrs
    types
    ;

  __functor =
    _: srcOrModule:
    let
      wrap = setDefaultModuleLocation "flake.nix#conflake";
      f = flip pipe [
        (setDefaultModuleLocation currentFile)
        mkConflake
        (x: x.config.finalOutputs)
      ];
    in
    if isPath srcOrModule then
      module:
      f {
        imports = [ (wrap module) ];
        config.src = srcOrModule;
      }
    else
      f (wrap srcOrModule);
}
