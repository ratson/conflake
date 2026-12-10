{
  description = "A simple, convention-based, opinionated toolkit for authoring Nix Flakes.";

  outputs =
    inputs:
    let
      lib = import ./nix/lib/default.nix inputs;
      inherit (lib) conflake;
    in
    conflake {
      inherit inputs;

      dir = ./nix;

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
        inherit lib;
        inherit (conflake) __functor;
      };
    };

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
}
