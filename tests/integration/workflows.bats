#!/usr/bin/env bats
# Runs the workflows' main scripts with this repo's actions, from one job to the next, on a local
# origin. Doesn't cover job conditions, job outputs or artifact names.

setup() {
  load ../helpers
  isolate
  workflows=$REPO_ROOT/.github/workflows
}

setup_project() {
  create_project
  create_origin
  checkout "$BATS_TEST_TMPDIR/update"
  set_context 'github.event.repository.default_branch || github.ref_name' main
  set_context runner.temp "$RUNNER_TEMP"
}

# Usage: run_workflow_step <workflow> <job> <text in its script>
run_workflow_step() {
  run_step "$workflows/$1.yml" ".jobs.$2.steps[] | select(.run == \"*$3*\")"
}

# Runs the update job up to the upload of the bundle, with an optional command just before it.
# Usage: update_packages [<command> [<argument>]...]
update_packages() {
  setup_project
  echo 2.0 >"$NEW_VERSIONS/alpha"
  run_workflow_step update-nix-packages update "git rev-parse"
  run_action update-nix-packages
  "$@"
  run_workflow_step update-nix-packages update "git bundle"
  local path
  path=$(yq '.jobs.update.steps[] | select(.with.name == "package-updates") | .with.path' \
    "$workflows/update-nix-packages.yml")
  download update-nix-packages "$(expand "$path")"
}

# Puts a file where the workflow's push job downloads its artifact.
# Usage: download <workflow> <file>
download() {
  local path
  path=$(yq '.jobs.push.steps[] | select(.uses == "actions/download-artifact@*") | .with.path' "$workflows/$1.yml")
  path=$(expand "$path")
  mkdir -p "$path"
  cp -- "$2" "$path/"
}

# Runs update-flake's push job, for a lock file with the given content.
push_lock() {
  local ref step='.jobs.push.steps[] | select(.uses == "*/commit-push@*") | .with' args=() name value
  ref=$(yq '.jobs.push.steps[] | select(.uses == "actions/checkout@*") | .with.ref' "$workflows/update-flake.yml")
  checkout "$(mktemp -d)" "$(expand "$ref")" || return
  echo "$1" >"$BATS_TEST_TMPDIR/flake.lock"
  download update-flake "$BATS_TEST_TMPDIR/flake.lock"
  run_workflow_step update-flake push "flake.lock" || return
  while IFS= read -r name; do
    value=$(yq "$step | .$name" "$workflows/update-flake.yml")
    args+=("$name=$(expand "$value")")
  done < <(yq "$step | keys | .[]" "$workflows/update-flake.yml")
  run_action commit-push "${args[@]}"
}

@test "update-nix-packages pushes the update job's commits" {
  update_packages
  checkout "$BATS_TEST_TMPDIR/push"
  run_workflow_step update-nix-packages push "git push"
  [[ $(origin log --format=%s main) == $'chore(alpha): update to 2.0\ninit' ]]
}

@test "update-nix-packages doesn't overwrite a branch that has moved on" {
  update_packages
  checkout "$BATS_TEST_TMPDIR/push"
  advance_origin
  run run_workflow_step update-nix-packages push "git push"
  [[ $status -ne 0 ]]
  [[ $output == *rejected* ]]
  [[ $(origin log -1 --format=%s main) == other ]]
}

change_and_revert_flake() {
  echo '# changed' >>flake.nix
  commit_all change
  git -c user.name=Test -c user.email=test@example.com revert --no-edit HEAD
}

@test "update-nix-packages doesn't push commits that touch files outside the directory" {
  update_packages change_and_revert_flake
  checkout "$BATS_TEST_TMPDIR/push"
  run run_workflow_step update-nix-packages push "git push"
  [[ $status -eq 1 ]]
  [[ $output == *"::error::Not pushed, because the updates change files outside pkgs: flake.nix"* ]]
  [[ $(origin log --format=%s main) == init ]]
}

@test "update-nix-packages doesn't push when the directory is empty or the repo's root" {
  update_packages
  checkout "$BATS_TEST_TMPDIR/push"
  local directory
  for directory in "" . ./; do
    set_context inputs.directory "$directory"
    run run_workflow_step update-nix-packages push "git push"
    [[ $status -eq 1 ]]
    [[ $output == *"::error::The package directory can't be empty or the repo's root"* ]]
  done
  [[ $(origin log --format=%s main) == init ]]
}

@test "update-nix-packages reports the packages that failed" {
  set_context needs.update.outputs.failed "alpha beta"
  run run_workflow_step update-nix-packages report "::error::"
  [[ $status -eq 1 ]]
  [[ $output == "::error::Failed to update: alpha beta" ]]
}

@test "update-flake pushes the lock file on top of the commit it checked" {
  setup_project
  run_workflow_step update-flake check "git rev-parse"
  # shellcheck disable=SC2016 # a GitHub expression
  [[ $(expand '${{ steps.commit.outputs.sha }}') == $(origin rev-parse main) ]]

  # shellcheck disable=SC2016 # a GitHub expression
  set_context needs.check.outputs.commit "$(expand '${{ steps.commit.outputs.sha }}')"
  push_lock '{}'
  [[ $(origin show main:flake.lock) == '{}' ]]
  [[ $(origin log -1 --format=%s main) == "chore(flake): update inputs" ]]

  # The branch has now moved on from the checked commit.
  run push_lock '{"other": true}'
  [[ $status -ne 0 ]]
  [[ $output == *rejected* ]]
  [[ $(origin show main:flake.lock) == '{}' ]]
}

@test "update-flake rejects an artifact without a regular lock file" {
  setup_project
  echo '{}' >"$BATS_TEST_TMPDIR/flake.lock"
  download update-flake "$BATS_TEST_TMPDIR/flake.lock"
  local lock=$RUNNER_TEMP/flake-lock/flake.lock

  ln -sf "$BATS_TEST_TMPDIR/flake.lock" "$lock"
  run run_workflow_step update-flake push "flake.lock"
  [[ $status -eq 1 ]]
  [[ $output == "::error::The artifact has no regular flake.lock" ]]

  rm "$lock"
  run run_workflow_step update-flake push "flake.lock"
  [[ $status -eq 1 ]]
  [[ $output == "::error::The artifact has no regular flake.lock" ]]
  [[ -z $(git status --porcelain) ]]
}

# Runs check's command, or its default one, in the fixture project.
# Usage: run_check [<command>]
run_check() {
  local default
  default=$(yq .on.workflow_call.inputs.command.default "$workflows/check.yml")
  set_context inputs.command "${1-$default}"
  run_workflow_step check check "nix develop"
}

@test "check runs just check in the dev shell by default" {
  create_project
  run run_check
  [[ $status -eq 0 ]]
  [[ $output == *"fixture just: check"* ]]
}

@test "check runs a custom command in the dev shell" {
  create_project
  run run_check 'just lint "a  b" | sed s/lint/piped/'
  [[ $status -eq 0 ]]
  [[ $output == *"fixture just: piped a  b"* ]]
}

@test "check fails when any part of the command fails" {
  create_project
  local command
  for command in 'just lint; false' $'just lint; false\necho continued' 'just lint; false | cat; echo continued'; do
    run run_check "$command"
    [[ $status -ne 0 ]]
    [[ $output == *"fixture just: lint"* ]]
    [[ $output != *continued* ]]
  done
}
