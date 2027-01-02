#!/usr/bin/env bats

setup() {
  load ../helpers
  isolate
  create_project
  commit_all init
}

# Usage: update_script <package directory> <body>
update_script() {
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$1/update.sh"
  chmod +x "$1/update.sh"
  commit_all "add update.sh"
}

assert_outputs() {
  [[ $(action_output update-nix-packages changed) == "$1" ]]
  [[ $(action_output update-nix-packages failed) == "$2" ]]
}

assert_clean() {
  [[ -z $(git status --porcelain) ]]
}

@test "commits each package that nix-update updates" {
  echo 2.0 >"$NEW_VERSIONS/alpha"
  echo 3.0 >"$NEW_VERSIONS/beta"
  run_action update-nix-packages

  assert_outputs true ""
  assert_clean
  [[ $(git log -2 --reverse --format=%s) == $'chore(alpha): update to 2.0\nchore(beta): update to 3.0' ]]
  [[ $(git show --format= --name-only HEAD) == pkgs/beta/version ]]
  [[ $(git log -1 --format='%an <%ae>') == "github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>" ]]
}

@test "commits nothing when everything is up to date" {
  run_action update-nix-packages
  assert_outputs false ""
  [[ $(git rev-list --count HEAD) == 1 ]]
}

@test "drops nix-update's changes when it fails, and goes on" {
  echo fail >"$NEW_VERSIONS/alpha"
  echo 2.0 >"$NEW_VERSIONS/beta"
  run run_action update-nix-packages
  [[ $status -eq 0 ]]
  [[ $output == *"::warning::alpha: nix-update failed"* ]]

  assert_outputs true alpha
  assert_clean
  [[ $(<pkgs/alpha/version) == 1.0 ]]
  [[ $(<pkgs/beta/version) == 2.0 ]]
}

@test "drops an update that doesn't build, and keeps the ones before it" {
  echo 2.0 >"$NEW_VERSIONS/alpha"
  echo unbuildable >"$NEW_VERSIONS/beta"
  run_action update-nix-packages

  assert_outputs true beta
  assert_clean
  [[ $(git log -1 --format=%s) == "chore(alpha): update to 2.0" ]]
}

@test "drops updates that fail nix flake check" {
  echo unchecked | tee "$NEW_VERSIONS"/{alpha,beta} >/dev/null
  run_action update-nix-packages

  assert_outputs false "alpha beta"
  assert_clean
  [[ $(git rev-list --count HEAD) == 1 ]]
}

@test "prefers update.sh, and gives it curl and jq from nixpkgs" {
  echo from-nix-update >"$NEW_VERSIONS/alpha"
  update_script pkgs/alpha 'curl | jq | tee pkgs/alpha/version'
  run_action update-nix-packages

  assert_outputs true ""
  [[ $(<pkgs/alpha/version) == from-curl-and-jq ]]
  [[ $(git log -1 --format=%s) == "chore(alpha): update to from-curl-and-jq" ]]
}

@test "uses nix-update when update.sh isn't executable" {
  update_script pkgs/alpha 'exit 1'
  chmod -x pkgs/alpha/update.sh
  commit_all "drop mode"
  echo 2.0 >"$NEW_VERSIONS/alpha"
  run_action update-nix-packages

  assert_outputs true ""
  [[ $(<pkgs/alpha/version) == 2.0 ]]
}

@test "joins the versions that update.sh prints, and commits its new files" {
  update_script pkgs/alpha $'touch pkgs/alpha/new\nprintf "a 1\\nb 2\\n"'
  run_action update-nix-packages
  [[ $(git log -1 --format=%s) == "chore(alpha): update to a 1, b 2" ]]
  [[ $(git show --format= --name-only HEAD) == pkgs/alpha/new ]]
}

@test "leaves the version out of the message when update.sh prints none" {
  update_script pkgs/alpha 'echo 2.0 >pkgs/alpha/version'
  run_action update-nix-packages
  [[ $(git log -1 --format=%s) == "chore(alpha): update" ]]
}

@test "checks the flake but doesn't build the package after update.sh" {
  update_script pkgs/alpha 'echo unbuildable >pkgs/alpha/version'
  update_script pkgs/beta 'echo unchecked >pkgs/beta/version'
  run_action update-nix-packages
  assert_outputs true beta
  assert_clean
}

@test "drops all changes of a failed update.sh" {
  update_script pkgs/alpha $'echo 2.0 >pkgs/alpha/version\ntouch pkgs/alpha/leftover\nexit 1'
  run run_action update-nix-packages
  [[ $status -eq 0 ]]
  [[ $output == *"::warning::alpha: update.sh failed"* ]]

  assert_outputs false alpha
  assert_clean
  [[ $(<pkgs/alpha/version) == 1.0 ]]
  [[ ! -e pkgs/alpha/leftover ]]
}

@test "lists a package once when its update.sh fails after a change that fails the checks" {
  update_script pkgs/alpha $'echo unchecked >pkgs/alpha/version\nexit 1'
  run_action update-nix-packages
  assert_outputs false alpha
  assert_clean
}

@test "updates only the given directory, with or without a trailing slash" {
  echo 2.0 >"$NEW_VERSIONS/alpha"
  mkdir -p tools/gamma
  update_script tools/gamma 'echo x >>tools/gamma/file'
  run_action update-nix-packages directory=tools
  run_action update-nix-packages directory=tools/
  assert_outputs true ""
  [[ $(git log -3 --format=%s) == $'chore(gamma): update\nchore(gamma): update\nadd update.sh' ]]
}

@test "does nothing in a directory without packages" {
  mkdir empty
  touch empty/file
  run_action update-nix-packages directory=empty
  assert_outputs false ""
}

@test "fails when the directory is missing, empty or the filesystem's root" {
  local directory
  for directory in missing "" /; do
    run run_action update-nix-packages directory="$directory"
    [[ $status -eq 1 ]]
    [[ $output == "::error::No package directory at '$directory'" ]]
  done
}

@test "drops an update that changes files outside its package, even in its own commit" {
  update_script pkgs/alpha $'echo 2.0 >pkgs/alpha/version\necho 2.0 >pkgs/beta/version'
  update_script pkgs/beta $'echo "# changed" >>flake.nix\ngit commit -qam sneaky'
  local start
  start=$(git rev-parse HEAD)
  run run_action update-nix-packages
  [[ $status -eq 0 ]]
  [[ $output == *"::warning::alpha: dropped the update because it changed files outside pkgs/alpha"* ]]
  [[ $output == *"::warning::beta: dropped the update because it changed files outside pkgs/beta"* ]]

  assert_outputs false "alpha beta"
  assert_clean
  [[ $(git rev-parse HEAD) == "$start" ]]
}

@test "removes characters from the version that could mean something in a commit message" {
  update_script pkgs/alpha $'echo 2.0 >pkgs/alpha/version\necho "2.0 fixes #1 @user"'
  run_action update-nix-packages
  [[ $(git log -1 --format=%s) == "chore(alpha): update to 2.0 fixes 1 user" ]]
}
