# ci

## CI/CD of its own

This repo provides CI/CD to other projects. The only CI/CD it runs itself is `update.yml`, which updates its flake with `update-flake.yml` on Tuesdays at 09:00 SAST. Every other workflow in `.github/workflows/` is triggered only by `workflow_call`. Never add another trigger, a workflow that checks, tests or releases this repo, or a dependency update bot. Its checks run locally instead: lefthook runs the linters before a commit and the tests before a push.

## Tests

Every change in behaviour to a workflow or action needs tests, in [bats](https://bats-core.readthedocs.io/). Run them all with `nix develop -c just test`. They need no network.

- **Unit** (`tests/unit/`): one action on its own, in `<action>.bats`, or what the workflow files declare, in `workflows.bats`.
- **Integration** (`tests/integration/`): a workflow's scripts and this repo's actions together, from one job to the next, on a local origin.

Run the real steps from the YAML files with the functions in `tests/helpers.bash`, never a copy of their scripts. Cover the failures too, above all the checks that stop a push.

## Versioning

Releases follow [Semantic Versioning](https://semver.org/) as git tags: a fixed `vMAJOR.MINOR.PATCH` for each release, and a major tag (`v1`) that moves to the newest release of that major version. Projects call this repo with `@v1`. Calling a workflow at a fixed version doesn't pin its actions, which it always calls by major tag.

The public interface is what callers see: the names, inputs, outputs, defaults, required permissions and behaviour of the workflows in `.github/workflows/` that use `workflow_call`, and of the actions in `actions/`.

| Bump | When | Commit |
| --- | --- | --- |
| Major | A caller may have to change something: a workflow, action, input or output removed or renamed, a new required input, a changed default, or more permissions needed | `<type>!:` with a `BREAKING CHANGE:` footer |
| Minor | A new workflow, action, optional input or output | `feat:` |
| Patch | A fix or internal change to a workflow or action that callers don't have to act on | `fix:`, `perf:`, `refactor:`, or `chore:` for a dependency bump |
| None | Only docs, tests or dev tooling changed | `docs:`, `test:`, `chore:` |

Judge the bump from the diff, not only the commit type, and give the commit the type that matches.

### Releasing

After committing or merging to `main`, or to a `release/vN` branch (see Backporting):

1. Find the last release of that branch's major version, such as `git tag -l 'v2.*.*' --sort=-v:refname | head -n 1` for v2. A tag that isn't on GitHub (`git ls-remote --tags origin`) isn't a release: it's left over from a failed push, so have the user undo it as in step 6. If there are no releases at all, the next version is `v1.0.0`.
2. Review everything in `git diff <last release>..<branch>`. The largest bump wins, applied once: reset the lower numbers to 0, and never bump once per commit.
3. Report the next version with a one-line reason, or say that no release is needed.
4. If one is needed, always prompt the user to run the tag and push commands, with the real versions filled in. Never run them yourself, with `git`, `gh` or a script. For `v2.1.0` on `main`:

   ```bash
   git tag -a v2.1.0 -m v2.1.0 main
   git tag -f -a v2 -m v2 'v2.1.0^{}'
   nix develop -c git push --atomic origin main v2.1.0 +v2
   ```

   Have the released branch checked out for the push, since the pre-push hook tests the checked-out files.
5. When the user says they ran them, check that the branch and both tags on GitHub match the local ones.
6. If the push failed, nothing reached GitHub. Prompt the user to undo the local tags, then fix the cause and start again from step 1:

   ```bash
   git tag -d v2.1.0 v2
   git fetch origin tag v2 # skip for a new major version, which has no v2 on GitHub yet
   ```

Never move or reuse a `vMAJOR.MINOR.PATCH` tag. Fix a bad release with a new patch. For a new major version, change `@v1` to `@v2` in `.github/workflows/` and `README.md` as part of the breaking change, create the new major tag, and leave the old one where it is.

The workflows call this repo's actions by major tag, so a branch and its tags must reach GitHub together.

### Backporting

`main` holds the newest major version. An older one gets fixes on its own branch, `release/v1` for v1, created from its last release when first needed.

1. Fix the bug on `main` first. If it's only in the older version, fix it on the release branch directly.
2. Check whether older major versions have the bug too. If so, tell the user which, and let them decide whether to backport.
3. Prompt the user to run the backport, since it commits:

   ```bash
   git switch -c release/v1 'v1^{}' # later: git switch release/v1
   git cherry-pick -x <commit>
   ```

4. Check that the result keeps `@v1` in `.github/workflows/` and `README.md`, and breaks nothing for v1 callers. Never backport a breaking change.
5. Release each major version separately with the steps above. Each gets its own bump from its own diff, so one change can ship as `v2.1.0` and `v1.11.0`, or a fix alone as `v2.0.1` and `v1.10.1`. A v1 release moves only `v1`, never `v2`:

   ```bash
   git tag -a v1.11.0 -m v1.11.0 release/v1
   git tag -f -a v1 -m v1 'v1.11.0^{}'
   nix develop -c git push --atomic origin release/v1 v1.11.0 +v1
   ```
