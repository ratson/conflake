{ lib, ... }:

let
  inherit (builtins)
    all
    isAttrs
    isPath
    length
    ;
  inherit (lib)
    composeManyExtensions
    fix
    getFiles
    getValues
    head
    isFunction
    mkOptionType
    pipe
    showFiles
    showOption
    ;
  inherit (lib.types)
    coercedTo
    either
    lazyAttrsOf
    listOf
    nonEmptyStr
    oneOf
    package
    uniq
    ;
in
fix (self: {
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
})
