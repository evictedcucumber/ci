#!/usr/bin/env bash
# Updates each package in a flake's package directory and commits the ones that still pass.
# Usage: update-packages.sh <directory>
# Needs nix, git, a flake input named nixpkgs, and GITHUB_OUTPUT.
set -euo pipefail
shopt -s nullglob

directory=${1%/}
failed=()

warn_failed() {
  echo "::warning::$1: $2"
  [[ " ${failed[*]} " == *" $1 "* ]] || failed+=("$1")
}

# nix flake check may not cover the package. One with an update.sh may not be a derivation.
passes() {
  nix flake check -L || return
  [[ -x $directory/$1/update.sh ]] || nix build --no-link -L ".#$1"
}

# nix-update fails on flakes with Nix 2.35: https://github.com/Mic92/nix-update/issues/687
# shellcheck disable=SC2016 # ${...} is Nix interpolation
nix_update=$(nix build --impure --no-link --print-out-paths --expr '
  let pkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
  in pkgs.nix-update.override { nix = pkgs.nixVersions.nix_2_34 or pkgs.nix; }')/bin/nix-update

start=$(git rev-parse HEAD)
for dir in "$directory"/*/; do
  dir=${dir%/}
  pkg=${dir##*/}
  updated=
  if [[ -x $dir/update.sh ]]; then
    # Keep the changes to tracked files that a failed update.sh finished.
    updated=$(nix shell --inputs-from . nixpkgs#curl nixpkgs#jq -c "$dir/update.sh") || {
      warn_failed "$pkg" "update.sh failed"
      git clean -fdq -- "$dir"
    }
  elif ! { "$nix_update" --flake "$pkg" && updated=$(nix eval --raw ".#$pkg.version"); }; then
    warn_failed "$pkg" "nix-update failed"
    git checkout -q -- "$dir"
    git clean -fdq -- "$dir"
  fi

  git add -- "$dir"
  if git diff --cached --quiet -- "$dir"; then
    continue
  fi
  git commit -m "chore($pkg): update${updated:+ to ${updated//$'\n'/, }}" -- "$dir"
  if ! passes "$pkg"; then
    warn_failed "$pkg" "dropped the update because its checks failed"
    git reset -q --hard HEAD~1
  fi
done

changed=true
if [[ $(git rev-parse HEAD) == "$start" ]]; then
  changed=false
fi
{
  echo "changed=$changed"
  echo "failed=${failed[*]}"
} >>"$GITHUB_OUTPUT"
