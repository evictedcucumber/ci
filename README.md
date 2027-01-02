# ci

Common CI/CD steps for my projects, as reusable GitHub Actions.

- **Reusable workflows** (whole jobs) live in `.github/workflows/<name>.yml` and are triggered by `workflow_call`.
- **Composite actions** (single steps) live in `actions/<name>/action.yml`.

## Use

The update workflows push to the default branch without a review. Passing the checks only shows that an update works, not that it's safe. The push fails if a branch protection rule blocks it, and doesn't start the project's own `on: push` workflows.

An exact version, such as `@v1.0.0`, pins a workflow but not the actions it runs, which always come from the newest `v1`.

### Check a project

`check.yml` runs a command in the default dev shell of the project's flake, and fails if any part of the command does. Add this to a project as `.github/workflows/ci.yml`:

```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:

permissions:
  contents: read

jobs:
  check:
    uses: evictedcucumber/ci/.github/workflows/check.yml@v1
    with:
      command: just check # optional, this is the default
```

### Update flake inputs

`update-flake.yml` updates `flake.lock`, runs `nix flake check`, and commits the result to the default branch only if the check passes. Add this to a project as `.github/workflows/update.yml`:

```yaml
name: Update

on:
  schedule:
    - cron: "0 23 * * *"
  workflow_dispatch:

permissions:
  contents: read

jobs:
  update:
    permissions:
      contents: write
    uses: evictedcucumber/ci/.github/workflows/update-flake.yml@v1
    with:
      # Optional: nix flake check doesn't build packages, dev shells or NixOS hosts
      build: |
        .#devShells.x86_64-linux.default
```

### Update a flake's packages

`update-nix-packages.yml` updates every package in `pkgs/<name>/`, or in the folder set by its `directory` input, with its own `update.sh` if it has one and `nix-update` otherwise. It commits each update that passes `nix flake check` and, for `nix-update` packages, still builds, and drops one that changes tracked files outside its own folder. Then it fails the run if any package failed. [Its action](actions/update-nix-packages/action.yml) lists what the flake and each `update.sh` need. To update the inputs first, call both:

```yaml
jobs:
  inputs:
    permissions:
      contents: write
    uses: evictedcucumber/ci/.github/workflows/update-flake.yml@v1

  packages:
    needs: inputs
    if: ${{ !cancelled() }} # update the packages even if the inputs failed
    permissions:
      contents: write
    uses: evictedcucumber/ci/.github/workflows/update-nix-packages.yml@v1
```

### Actions

Use these as steps in your own jobs, as `evictedcucumber/ci/actions/<name>@v1`. Each `action.yml` lists its inputs.

`check-flake` and `update-nix-packages` run code from the updates, and an `update.sh` runs outside the Nix sandbox. Run them in a job with `contents: read` and `persist-credentials: false` on its checkout, and push from a separate job, as [`update-flake.yml`](.github/workflows/update-flake.yml) does.

- `update-flake-inputs`: update `flake.lock` and report whether it changed
- `check-flake`: run `nix flake check` and build extra outputs
- `update-nix-packages`: update packages and make a local commit for each one that passes
- `commit-push`: commit files and push them to a branch

## Develop

Run `nix develop`, or `direnv allow` once, to get the tools and install the git hooks. The dev shell supports only `x86_64-linux`. Then:

```bash
just check # lint and check the formatting of every file
just test  # run the unit and integration tests, which need Nix but no network
```
