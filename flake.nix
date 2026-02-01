{
  description = "A convention-based configuration framework for Nix Flakes.";

  outputs =
    { nixpkgs, ... }:
    let
      conflake = import ./lib.nix nixpkgs.lib;
    in
    {
      inherit (conflake) __functor;

      lib = conflake;
    };

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
}
