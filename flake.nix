{
  description = "Reusable GitHub Actions workflows and steps";

  inputs = {
    my-nixpkgs.url = "github:evictedcucumber/nixpkgs";
    nixpkgs.follows = "my-nixpkgs/nixpkgs";
  };

  outputs =
    { nixpkgs, my-nixpkgs, ... }:
    let
      pkgs = import nixpkgs {
        system = "x86_64-linux";
        overlays = [ my-nixpkgs.overlays.default ];
      };
    in
    {
      devShells.x86_64-linux.default = pkgs.mkShell {
        packages = [
          pkgs.actionlint
          pkgs.lefthook
          pkgs.nixfmt
          pkgs.shellcheck # actionlint uses it to check `run:` scripts
        ];
        shellHook = "lefthook install >/dev/null";
      };
    };
}
