{
  description = "Stands in for nixpkgs, so that the tests need no network";

  outputs =
    { self }:
    let
      # Links ./<name> into $out without needing a shell or coreutils.
      mkTool =
        name:
        derivation {
          inherit name;
          system = "builtin";
          builder = "builtin:buildenv";
          manifest = "/dummy";
          derivations = [
            "true"
            5
            1
            "${self}/${name}"
          ];
        };
    in
    {
      legacyPackages.x86_64-linux = {
        curl = mkTool "curl";
        jq = mkTool "jq";
        just = mkTool "just";
        nix = "nix";
        nixVersions.nix_2_34 = "nix_2_34";
        nix-update.override =
          { nix }:
          assert nix == "nix_2_34";
          mkTool "nix-update";
      };
    };
}
