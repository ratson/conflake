inputs:

let
  inherit (inputs.nixpkgs) lib;
in
lib.makeExtensible (self: {
  attrsets = import ./attrsets.nix { inherit lib; };

  conflake = import ./conflake.nix {
    inherit inputs;
    lib' = self;
  };

  filesystem = import ./filesystem.nix { inherit lib; };

  types = import ./types.nix { inherit lib; };

  inherit (self.attrsets)
    pickAttrs
    selectAttrs'
    transposeAttrs
    ;

  inherit (self.filesystem) collectPaths;
})
