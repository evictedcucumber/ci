#!/usr/bin/env bats

setup() {
  load ../helpers
  isolate
  create_project
}

@test "fails when a check fails" {
  echo unchecked >pkgs/alpha/version
  run run_action check-flake build=.#beta
  [[ $status -ne 0 ]]
  [[ $output == *"versions is broken"* ]]
}

@test "builds only the outputs it is given" {
  echo unbuildable >pkgs/beta/version
  run_action check-flake
  run_action check-flake build=.#alpha
  [[ ! -e result ]]
}

@test "fails when any of the outputs doesn't build" {
  echo unbuildable >pkgs/beta/version
  run run_action check-flake build=$'.#alpha\n\n  \n.#beta\n'
  [[ $status -ne 0 ]]
  [[ $output == *"beta is broken"* ]]
}
