# Runs the steps of the actions and workflows the way GitHub does, on local repos.
# shellcheck shell=bash

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export REPO_ROOT

# Values for ${{ }} expressions, by expression.
declare -gA context=()

# Usage: set_context <expression> <value>
set_context() {
  context[$1]=$2
}

isolate() {
  # Git sets these for hooks, and they would point the tests at this repo.
  local var
  for var in $(git rev-parse --local-env-vars); do unset "$var"; done
  unset XDG_CONFIG_HOME XDG_CACHE_HOME XDG_DATA_HOME XDG_STATE_HOME

  export HOME=$BATS_TEST_TMPDIR/home
  export RUNNER_TEMP=$BATS_TEST_TMPDIR/runner
  export NEW_VERSIONS=$BATS_TEST_TMPDIR/new-versions
  export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=$HOME/.gitconfig
  export NIX_CONFIG=$'extra-experimental-features = nix-command flakes\nflake-registry =\nsubstituters ='
  mkdir -p "$HOME" "$RUNNER_TEMP" "$NEW_VERSIONS" "$BATS_TEST_TMPDIR/outputs"
  # Like a runner, have no identity to commit with.
  git config --global user.useConfigOnly true
  git config --global init.defaultBranch main
}

commit_all() {
  git add -A
  git -c user.name=Test -c user.email=test@example.com commit -qm "$1"
}

# Creates the fixture project, uncommitted, and enters it.
create_project() {
  cp -r "$REPO_ROOT/tests/fixture/project" "$BATS_TEST_TMPDIR/project"
  cd "$BATS_TEST_TMPDIR/project" || return
  local bash
  bash=$(realpath "$(command -v bash)") || return
  printf '%s' "${bash%/bin/*}" >bash-path
  git init -q
  git add -A
  nix flake lock --override-input nixpkgs "path:$REPO_ROOT/tests/fixture/nixpkgs"
  git add flake.lock
}

# Pushes the current directory as the first commit of a new origin.
create_origin() {
  git init -q
  commit_all init
  git clone -q --bare . "$BATS_TEST_TMPDIR/origin"
}

# Checks out a commit, or origin's main, at a detached HEAD, as actions/checkout does for a commit.
# Usage: checkout <directory> [<commit>]
checkout() {
  git clone -q "$BATS_TEST_TMPDIR/origin" "$1"
  cd "$1" || return
  git checkout -q --detach "${2:-HEAD}"
}

origin() {
  git -C "$BATS_TEST_TMPDIR/origin" "$@"
}

advance_origin() {
  git clone -q "$BATS_TEST_TMPDIR/origin" "$BATS_TEST_TMPDIR/other"
  (
    cd "$BATS_TEST_TMPDIR/other" || exit
    echo other >other
    commit_all other
    git push -q origin main
  )
}

# Replaces each ${{ }} with its value from context, or from the output of a step that ran.
# shellcheck disable=SC2016 # not shell expressions
expand() {
  local text=$1 result='' expression value
  while [[ $text == *'${{ '*' }}'* ]]; do
    result+=${text%%'${{ '*}
    text=${text#*'${{ '}
    expression=${text%%' }}'*}
    text=${text#*' }}'}
    if [[ -v context[$expression] ]]; then
      value=${context[$expression]}
    elif [[ $expression =~ ^steps\.([a-z-]+)\.outputs\.([a-z-]+)$ ]]; then
      value=$(sed -n "s/^${BASH_REMATCH[2]}=//p" "$BATS_TEST_TMPDIR/outputs/${BASH_REMATCH[1]}") || return
    else
      echo "no value for expression: $expression" >&2
      return 1
    fi
    result+=$value
  done
  printf '%s' "$result$text"
}

# Usage: run_step <file> <yq path of the step>
run_step() {
  local file=$1 step=$2 id name value script=$BATS_TEST_TMPDIR/step.sh
  local env=() shell=(bash -e)
  id=$(yq "$step | .id // \"none\"" "$file")
  while IFS= read -r name; do
    value=$(yq "$step | .env.$name" "$file")
    value=$(expand "$value") || return
    env+=("$name=$value")
  done < <(yq "$step | .env // {} | keys | .[]" "$file")
  if [[ $(yq "$step | .shell" "$file") == bash ]]; then
    shell=(bash --noprofile --norc -eo pipefail)
  fi
  yq -e "$step | .run" "$file" >"$script" || return
  : >"$BATS_TEST_TMPDIR/outputs/$id"
  env "${env[@]}" GITHUB_OUTPUT="$BATS_TEST_TMPDIR/outputs/$id" \
    GITHUB_ACTION_PATH="$(dirname "$file")" "${shell[@]}" "$script"
}

# Usage: run_action <name> [<input>=<value>]...
run_action() {
  local file=$REPO_ROOT/actions/$1/action.yml name arg condition count i
  shift
  while IFS= read -r name; do
    set_context "inputs.$name" "$(yq ".inputs.$name.default // \"\"" "$file")"
  done < <(yq '.inputs // {} | keys | .[]' "$file")
  for arg; do set_context "inputs.${arg%%=*}" "${arg#*=}"; done

  count=$(yq '.runs.steps | length' "$file")
  for ((i = 0; i < count; i++)); do
    condition=$(yq ".runs.steps[$i].if // \"\"" "$file")
    if [[ $condition =~ ^(inputs\.[a-z-]+)\ !=\ \'\'$ ]]; then
      [[ -n ${context[${BASH_REMATCH[1]}]} ]] || continue
    elif [[ -n $condition ]]; then
      echo "unsupported condition: $condition" >&2
      return 1
    fi
    run_step "$file" ".runs.steps[$i]" || return
  done
}

# Usage: action_output <action> <output>
action_output() {
  expand "$(yq ".outputs.$2.value" "$REPO_ROOT/actions/$1/action.yml")"
}
