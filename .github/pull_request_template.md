## Summary

<!-- One or two sentences describing what this pull request changes and why. -->

## Motivation

<!-- The problem being solved, the user-facing impact, or the engineering goal. -->

## Changes

<!-- Bullet list of the concrete changes, grouped by area where useful. -->

-

## Verification

<!-- How the change was verified: manual steps, tests added or run, builds performed. -->

- [ ] `make preflight` exits with 0
- [ ] `make lint` passes with zero warnings
- [ ] `make test` passes locally
- [ ] New or updated tests cover the change

## Governance Checklist

- [ ] Commit history is linear and every commit was created with
      `git commit --no-verify -s` after `rm -f .git/hooks/*`
- [ ] Every commit message is trailer-free (no `Signed-off-by`, `Co-authored-by`, or other `Token: value` footer)
- [ ] All text is strict, idiomatic English with no external project names,
      upstream fork mentions, or automated-tool attribution
- [ ] No single-child nested directories were introduced; every new directory
      contains files and its parent still contains direct files
- [ ] Integrated modules keep their native layout intact and identifiers are
      sanitized into IyanZign without breaking runtime paths
- [ ] Swift code compiles in the Swift 6 language mode under strict
      concurrency checking
- [ ] `CHANGELOG.md` updated under `## [Unreleased]` for user-visible changes
- [ ] Documentation (`README.md`, `Docs/ARCHITECTURE.md`, `Docs/INSTALLATION.md`)
      updated where behavior or layout changed
- [ ] No secrets, certificates, provisioning profiles, or keystores committed

## Screenshots or Recordings

<!-- Attach visual evidence for user interface changes; remove this section otherwise. -->

## Linked Issues

<!-- Reference related issues with "Closes #123" or "Relates to #123". -->
