set shell := ["bash", "-euo", "pipefail", "-c"]
set positional-arguments

# List recipes
default:
    @just --list

# Lint and check the formatting of every file
check:
    lefthook run pre-commit --all-files

# Run the tests, which need Nix but no network
test:
    bats --jobs 8 tests
