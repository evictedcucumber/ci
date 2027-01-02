{
  description = "Reusable GitHub Actions workflows and steps";

  inputs = {
    my-nixpkgs.url = "github:evictedcucumber/nixpkgs";
    nixpkgs.follows = "my-nixpkgs/nixpkgs";
  };

  outputs = {
    nixpkgs,
    my-nixpkgs,
    ...
  }: let
    pkgs = import nixpkgs {
      system = "x86_64-linux";
      overlays = [my-nixpkgs.overlays.default];
    };
  in {
    devShells.x86_64-linux.default = pkgs.mkShell {
      packages = [
        pkgs.actionlint
        pkgs.alejandra
        pkgs.bash-language-server
        pkgs.bats
        pkgs.just
        pkgs.just-lsp
        pkgs.lefthook
        pkgs.nixd
        pkgs.parallel # for bats --jobs
        pkgs.rumdl
        pkgs.shellcheck # actionlint uses it to check `run:` scripts
        pkgs.shfmt
        pkgs.vscode-langservers-extracted # JSON language server
        pkgs.yaml-language-server
        pkgs.yq-go # reads the workflows and actions for the tests and shellcheck
      ];
      shellHook = "lefthook install >/dev/null";
    };
  };
}
