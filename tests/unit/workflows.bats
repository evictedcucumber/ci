#!/usr/bin/env bats
# Checks what actionlint can't about the workflow files: that they only run when called, apart from
# update.yml, how they use this repo's actions, and that code from an update never runs with write access.

setup() {
  load ../helpers
  workflows=$REPO_ROOT/.github/workflows
}

@test "this repo's only CI/CD is its weekly flake update" {
  [[ $(yq -o json -I 0 .on "$workflows/update.yml") == '{"schedule":[{"cron":"0 7 * * 2"}]}' ]]
  [[ $(yq '.jobs[].uses' "$workflows/update.yml") == ./.github/workflows/update-flake.yml ]]

  local workflow
  for workflow in "$workflows"/*; do
    [[ $workflow != */update.yml ]] || continue
    [[ $(yq -o json -I 0 '.on | keys' "$workflow") == '["workflow_call"]' ]]
  done
  [[ -z $(find "$REPO_ROOT" -maxdepth 2 \( -name 'dependabot.*' -o -name 'renovate.*' -o -name '.renovaterc*' \)) ]]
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
      file=$REPO_ROOT/actions/$action/action.yml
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
        yq -e ".outputs | has(\"$output\")" "$REPO_ROOT/actions/$action/action.yml"
      done < <(grep -oP "steps\.$id\.outputs\.\K[\w-]+" "$workflow" | sort -u)
    done < <(own_steps "$workflow")
  done
  [[ $count -gt 0 ]]
}

@test "other repos' actions are pinned to a commit" {
  run grep -rhP 'uses: (?!\./)(?!evictedcucumber/ci/)(?!\S+@[0-9a-f]{40} # v)' "$workflows" "$REPO_ROOT/actions"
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
