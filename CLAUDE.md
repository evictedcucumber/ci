# ci

## Versioning

Releases follow [Semantic Versioning](https://semver.org/) as git tags: a fixed `vMAJOR.MINOR.PATCH` for each release, and a major tag (`v1`) that moves to the newest release of that major version. Projects call this repo with `@v1`.

The public interface is what callers see: the names, inputs, outputs, defaults, required permissions and behaviour of the workflows in `.github/workflows/` that use `workflow_call`, and of the actions in `actions/`.

| Bump | When | Commit |
| --- | --- | --- |
| Major | A caller may have to change something: a workflow, action, input or output removed or renamed, a new required input, a changed default, or more permissions needed | `<type>!:` with a `BREAKING CHANGE:` footer |
| Minor | A new workflow, action, optional input or output | `feat:` |
| Patch | A fix or internal change to a workflow or action that callers don't have to act on | `fix:`, `perf:`, `refactor:`, or `chore:` for a dependency bump |
| None | Only docs, tests or dev tooling changed | `docs:`, `test:`, `chore:` |

Judge the bump from the diff, not only the commit type, and give the commit the type that matches.

After committing or merging to `main`:

1. Find the last release with `git tag -l 'v*.*.*' --sort=-v:refname | head -n 1`. If there is none, the next version is `v1.0.0`.
2. Review everything in `git diff <last release>..main`. The largest bump wins, applied once: reset the lower numbers to 0, and never bump once per commit.
3. Report the next version with a one-line reason, or say that no release is needed.
4. If one is needed, tag it, then use `gh` to update `main` and both tags on GitHub. In this repo only, this overrides the global rules against pushing and creating tags.

   ```bash
   git tag -a v1.2.3 -m v1.2.3 main
   git tag -f -a v1 -m v1 'v1.2.3^{}'
   ```

Never move or reuse a `vMAJOR.MINOR.PATCH` tag. Fix a bad release with a new patch. For a new major version, change `@v1` to `@v2` in `.github/workflows/` and `README.md` as part of the breaking change, create the new major tag, and leave the old one where it is.

The workflows call this repo's actions by major tag, so `main` and its tags must reach GitHub together.
