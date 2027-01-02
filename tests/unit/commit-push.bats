#!/usr/bin/env bats

setup() {
  load ../helpers
  isolate
  mkdir "$BATS_TEST_TMPDIR/project"
  cd "$BATS_TEST_TMPDIR/project" || return
  echo old | tee a "b c" unrelated >/dev/null
  create_origin
  checkout "$BATS_TEST_TMPDIR/work"
}

@test "commits the files as github-actions[bot] and pushes them" {
  echo new | tee a "b c" >/dev/null
  # shellcheck disable=SC2016 # must not expand
  local message='fix: "quotes" & $HOME'
  run_action commit-push files=$'a\n\n  \nb c\n' message="$message" branch=main

  [[ $(origin show main:a) == new ]]
  [[ $(origin show "main:b c") == new ]]
  [[ $(origin log -1 --format=%s main) == "$message" ]]
  [[ $(origin log -1 --format='%an <%ae>' main) == "github-actions[bot] <41898282+github-actions[bot]@users.noreply.github.com>" ]]
}

@test "commits a new file" {
  echo new >created
  run_action commit-push files=created message=add branch=main
  [[ $(origin show main:created) == new ]]
}

@test "leaves out other changes, even staged ones" {
  echo new | tee a unrelated >/dev/null
  git add unrelated
  run_action commit-push files=a message=update branch=main
  [[ $(origin show main:a) == new ]]
  [[ $(origin show main:unrelated) == old ]]
}

@test "does nothing if the files are unchanged" {
  echo new >unrelated
  run run_action commit-push files=a message=update branch=main
  [[ $status -eq 0 ]]
  [[ $output == "Nothing to commit" ]]
  [[ $(origin rev-list --count main) == 1 ]]
}

@test "pushes to a branch that doesn't exist yet" {
  echo new >a
  run_action commit-push files=a message=update branch=feature/x
  [[ $(origin show feature/x:a) == new ]]
  [[ $(origin show main:a) == old ]]
}

@test "fails without overwriting a branch that has moved on" {
  advance_origin
  echo new >a
  run run_action commit-push files=a message=update branch=main
  [[ $status -ne 0 ]]
  [[ $output == *rejected* ]]
  [[ $(origin log -1 --format=%s main) == other ]]
}

@test "fails if a file doesn't exist" {
  run run_action commit-push files=missing message=update branch=main
  [[ $status -ne 0 ]]
  [[ $output == *"did not match any files"* ]]
}

@test "pushes when the branch is still at the expected commit" {
  echo new >a
  run_action commit-push files=a message=update branch=main expected-head="$(git rev-parse HEAD)"
  [[ $(origin show main:a) == new ]]
}

@test "doesn't restore commits removed from the branch since the expected one" {
  advance_origin
  checkout "$BATS_TEST_TMPDIR/newer"
  origin update-ref refs/heads/main main~1
  echo new >a
  run run_action commit-push files=a message=update branch=main expected-head="$(git rev-parse HEAD)"
  [[ $status -ne 0 ]]
  [[ $output == *rejected* ]]
  [[ $(origin log --format=%s main) == init ]]
}

@test "doesn't overwrite an expected commit that isn't in the checkout" {
  advance_origin
  git fetch -q origin
  echo new >a
  run run_action commit-push files=a message=update branch=main expected-head="$(git rev-parse origin/main)"
  [[ $status -ne 0 ]]
  [[ $(origin log -1 --format=%s main) == other ]]
}
