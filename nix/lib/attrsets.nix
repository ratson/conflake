{ lib, ... }:

let
  inherit (builtins) attrValues elem mapAttrs;
  inherit (lib)
    filterAttrs
    fix
    flip
    foldAttrs
    mergeAttrs
    pipe
    ;
in
fix (self: {
  pickAttrs = names: filterAttrs (k: _: elem k names);

  selectAttrs = name: mapAttrs (_: v: v.${name} or { });

  selectAttrs' = name: mapAttrs (_: self.selectAttrs name);

  transposeAttrs = flip pipe [
    (mapAttrs (k: mapAttrs (_: v: { ${k} = v; })))
    attrValues
    (foldAttrs mergeAttrs { })
  ];
})
