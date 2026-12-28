#!/usr/bin/env bash
# Updates each package in a flake's package directory and commits the ones that still pass.
# Usage: update-packages.sh <directory>
# Needs nix, git, a flake input named nixpkgs, and GITHUB_OUTPUT.
set -euo pipefail
shopt -s nullglob

directory=${1%/}
if [[ -z $directory || ! -d $directory ]]; then
  echo "::error::No package directory at '$1'"
  exit 1
fi
failed=()
# Keeps one hanging command from using up the job's time and losing the other updates.
limit=(timeout --verbose --kill-after=30s 30m)

warn_failed() {
  echo "::warning::$1: $2"
  failed+=("$1")
}

# nix flake check may not cover the package. One with an update.sh may not be a derivation.
passes() {
  "${limit[@]}" nix flake check -L || return
  [[ -x $directory/$1/update.sh ]] || "${limit[@]}" nix build --no-link -L ".#$1"
}

# Prints the uncommitted changes to tracked files outside a package's directory.
changes_outside() {
  git diff HEAD -- :/ ":(exclude,literal)$1"
}

# nix-update fails on flakes with Nix 2.35: https://github.com/Mic92/nix-update/issues/687
# nixpkgs makes a Nix version that it removes throw, so `or` alone isn't enough.
build_nix_update() {
  # shellcheck disable=SC2016 # ${...} is Nix interpolation
  nix build --impure --no-link --print-out-paths --expr '
    let
      pkgs = (builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.${builtins.currentSystem};
      pinned = builtins.tryEval (pkgs.nixVersions.nix_2_34 or pkgs.nix);
    in pkgs.nix-update.override { nix = if pinned.success then pinned.value else pkgs.nix; }'
}

# Updates a package with nix-update, and sets `updated` to its new version.
run_nix_update() {
  [[ -n $nix_update ]] || nix_update=$(build_nix_update) || return
  "${limit[@]}" "$nix_update/bin/nix-update" --flake "$1" || return
  updated=$(nix eval --raw ".#$1.version")
}

nix_update=
start=$(git rev-parse HEAD)
for dir in "$directory"/*/; do
  dir=${dir%/}
  pkg=${dir##*/}
  updated=
  error=
  head=$(git rev-parse HEAD)
  outside=$(changes_outside "$dir")
  if [[ -x $dir/update.sh ]]; then
    updated=$("${limit[@]}" nix shell --inputs-from . nixpkgs#curl nixpkgs#jq -c "$dir/update.sh") ||
      error="update.sh failed"
  elif ! run_nix_update "$pkg"; then
    error="nix-update failed"
  fi

  # Undo any commits and staging by the update, so that all its changes are checked below.
  git reset -q "$head"
  if [[ $(changes_outside "$dir") != "$outside" ]]; then
    error="${error:+$error; }dropped the update because it changed files outside $dir"
    git reset -q --hard
  fi
  if [[ -n $error ]]; then
    warn_failed "$pkg" "$error"
    git checkout -q -- "$dir"
    git clean -fdq -- "$dir"
    continue
  fi

  git add -- "$dir"
  if git diff --cached --quiet -- "$dir"; then
    continue
  fi
  updated=${updated//$'\n'/, }
  updated=${updated//[^[:alnum:] .,:_+~-]/} # so that text such as "fixes #1" can't close an issue
  git commit -m "chore($pkg): update${updated:+ to $updated}" -- "$dir"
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
