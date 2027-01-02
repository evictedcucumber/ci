#!/usr/bin/env bats
# Runs the workflows' main scripts on a local origin, and checks what actionlint can't: how they use
# this repo's actions, and that code from an update never runs with write access. Doesn't cover job
# conditions, job outputs or artifact names.

setup() {
  load helpers
  isolate
  workflows=$BATS_TEST_DIRNAME/../.github/workflows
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

# Runs the update job up to the upload of the bundle.
update_packages() {
  setup_project
  echo 2.0 >"$NEW_VERSIONS/alpha"
  run_workflow_step update-nix-packages update "git rev-parse"
  run_action update-nix-packages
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

# Prints the id, action and inputs of each step that uses one of this repo's actions.
own_steps() {
  # shellcheck disable=SC2016 # ${1} is for yq
  yq '.jobs[].steps[] | select(.uses == "evictedcucumber/ci/*")
    | [.id // "none", (.uses | sub("evictedcucumber/ci/actions/(.*)@.*", "${1}")),
      (.with // {} | keys | join(","))] | join(" ")' "$1"
}

@test "workflows give this repo's actions the inputs they declare" {
  local workflow action file given known required count=0
  for workflow in "$workflows"/*.yml; do
    while read -r _ action given; do
      count=$((count + 1))
      file=$BATS_TEST_DIRNAME/../actions/$action/action.yml
      known=$(yq '.inputs // {} | keys | .[]' "$file" | sort)
      required=$(yq '.inputs // {} | to_entries | .[] | select(.value.required) | .key' "$file" | sort)
      given=$(tr , '\n' <<<"$given" | sort)
      [[ -z $(comm -23 <(echo "$given") <(echo "$known")) ]]
      [[ -z $(comm -23 <(echo "$required") <(echo "$given")) ]]
    done < <(own_steps "$workflow")
  done
  [[ $count -gt 0 ]]
}

@test "workflows read only outputs that this repo's actions declare" {
  local workflow id action output count=0
  for workflow in "$workflows"/*.yml; do
    while read -r id action _; do
      while IFS= read -r output; do
        count=$((count + 1))
        yq -e ".outputs | has(\"$output\")" "$BATS_TEST_DIRNAME/../actions/$action/action.yml"
      done < <(grep -oP "steps\.$id\.outputs\.\K[\w-]+" "$workflow" | sort -u)
    done < <(own_steps "$workflow")
  done
  [[ $count -gt 0 ]]
}

@test "other repos' actions are pinned to a commit" {
  run grep -rhP 'uses: (?!evictedcucumber/ci/)(?!\S+@[0-9a-f]{40} # v)' "$workflows" "$BATS_TEST_DIRNAME/../actions"
  [[ $status -eq 1 ]]
}

@test "jobs that run Nix can't write to the repo" {
  local workflow job count=0
  for workflow in "$workflows"/*.yml; do
    [[ $(yq -o json -I 0 .permissions "$workflow") == '{"contents":"read"}' ]]
    while IFS= read -r job; do
      count=$((count + 1))
      [[ $(yq ".jobs.$job.permissions" "$workflow") == null ]]
      [[ $(yq ".jobs.$job.steps[] | select(.uses == \"actions/checkout@*\")
        | .with.persist-credentials" "$workflow") == false ]]
    done < <(yq '.jobs | to_entries | .[]
      | select(.value.steps[] | .uses == "cachix/install-nix-action@*") | .key' "$workflow")
  done
  [[ $count -gt 0 ]]
}
