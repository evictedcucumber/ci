{
  description = "A project to update. Version `unbuildable` fails the build, `unchecked` the check.";

  inputs.nixpkgs.url = "nixpkgs"; # the tests lock it to ../nixpkgs

  outputs =
    { ... }:
    let
      versions = builtins.mapAttrs (
        name: _: builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ./pkgs/${name}/version)
      ) (builtins.readDir ./pkgs);
      mkDerivation =
        name: ok:
        derivation {
          inherit name;
          system = "x86_64-linux";
          builder = "/bin/sh";
          args = [
            "-c"
            (if ok then "echo ok >$out" else "echo ${name} is broken; exit 1")
          ];
        };
    in
    {
      packages.x86_64-linux = builtins.mapAttrs (
        name: version: mkDerivation name (version != "unbuildable") // { inherit version; }
      ) versions;
      checks.x86_64-linux.versions = mkDerivation "versions" (
        !builtins.elem "unchecked" (builtins.attrValues versions)
      );
    };
}
