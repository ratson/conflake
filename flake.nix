{
  description = "A convention-based configuration framework for Nix Flakes.";

  outputs =
    { nixpkgs, ... }@inputs:
    let
      conflake = import ./lib.nix nixpkgs.lib;
    in
    conflake {
      inherit inputs;
      src = ./.;

      perSystem =
        { pkgs, ... }:
        {
          formatter = pkgs.nixfmt-tree;
        };

      outputs = {
        inherit (conflake) __functor;

        lib = { inherit conflake; };
      };
    };

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
}
