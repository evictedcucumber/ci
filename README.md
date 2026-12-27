# ci

Common CI/CD steps for my projects, as reusable GitHub Actions.

- **Reusable workflows** (whole jobs) live in `.github/workflows/<name>.yml` and are triggered by `workflow_call`.
- **Composite actions** (single steps) live in `actions/<name>/action.yml`.

## Use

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

`update-nix-packages.yml` updates every package in `pkgs/<name>/`, with its own `update.sh` if it has one and `nix-update` otherwise. It commits each update that passes `nix flake check` and, for `nix-update` packages, still builds. Then it fails the run if any package failed. [Its action](actions/update-nix-packages/action.yml) lists what the flake and each `update.sh` need. To update the inputs first, call both:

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

- `update-flake-inputs`: update `flake.lock` and report whether it changed
- `check-flake`: run `nix flake check` and build extra outputs
- `update-nix-packages`: update packages and make a local commit for each one that passes
- `commit-push`: commit files and push them to a branch

## Develop

Run `nix develop`, or `direnv allow` once, to get the tools and install the git hooks. Then:

```bash
just check # lint and check the formatting of every file
just test  # run the tests, which need Nix but no network
```
