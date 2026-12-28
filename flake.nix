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
          pkgs.bats
          pkgs.just
          pkgs.lefthook
          pkgs.nixfmt
          pkgs.parallel # for bats --jobs
          pkgs.shellcheck # actionlint uses it to check `run:` scripts
          pkgs.yq-go # reads the workflows and actions for the tests and shellcheck
        ];
        shellHook = "lefthook install >/dev/null";
      };
    };
}
