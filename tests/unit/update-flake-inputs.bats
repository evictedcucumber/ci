#!/usr/bin/env bats

setup() {
  load ../helpers
  isolate
  mkdir "$BATS_TEST_TMPDIR"/{dep,project}
  cd "$BATS_TEST_TMPDIR/project" || return
  cat >flake.nix <<EOF
{
  inputs.dep = {
    url = "path:$BATS_TEST_TMPDIR/dep";
    flake = false;
  };
  outputs = _: { };
}
EOF
  git init -q
  git add flake.nix
}

@test "reports a changed input and leaves the lock file uncommitted" {
  nix flake lock
  commit_all init
  echo changed >"$BATS_TEST_TMPDIR/dep/file"
  run_action update-flake-inputs
  [[ $(action_output update-flake-inputs changed) == true ]]
  [[ $(git status --porcelain) == " M flake.lock" ]]
}

@test "reports a new lock file" {
  commit_all init
  run_action update-flake-inputs
  [[ $(action_output update-flake-inputs changed) == true ]]
}

@test "reports no change when the inputs are up to date" {
  nix flake lock
  commit_all init
  echo untracked >other
  run_action update-flake-inputs
  [[ $(action_output update-flake-inputs changed) == false ]]
}

@test "fails when an input can't be fetched" {
  rm -r "$BATS_TEST_TMPDIR/dep"
  commit_all init
  run run_action update-flake-inputs
  [[ $status -ne 0 ]]
  [[ ! -s $BATS_TEST_TMPDIR/outputs/update ]]
}
