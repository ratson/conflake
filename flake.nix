{
  description = "A simple, convention-based, opinionated toolkit for authoring Nix Flakes.";

  outputs =
    inputs:
    let
      conflake = import ./nix/conflake.nix inputs;
    in
    conflake ./nix {
      inherit inputs;

      formatter = true;

      perSystem =
        { pkgs, ... }:
        {
          devShells.default = pkgs.mkShell {
            packages = builtins.attrValues {
              inherit (pkgs) bun oxfmt;
            };
          };
        };

      outputs = {
        inherit (conflake) __functor;

        lib = { inherit conflake; };
      };
    };

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
}
