# IyanZign Engineering Standards

This document is the single source of truth for how work is performed in the
IyanZign repository. It binds every contributor and every automated agent that
reads, writes, builds, or publishes here. Where any other document disagrees,
this one wins.

## 1. Identity

| Item                  | Value                                                                  |
| --------------------- | ---------------------------------------------------------------------- |
| Product               | IyanZign                                                               |
| Bundle identifier     | `com.iyanzign.app`                                                     |
| URL scheme            | `iyanzign://`                                                          |
| App Group             | `group.com.iyanzign.app`                                               |
| Author and maintainer | Iyan Mahbub (`118460787+iyanmahbub@users.noreply.github.com`)         |
| Repository            | `https://github.com/iyanmahbub/IyanZign`                               |
| Default branch        | `main`                                                                 |
| License               | GNU GPL-3.0 (see `LICENSE`)                                            |
| Language              | Swift 6 language mode, strict concurrency checking enabled             |

## 2. Commit Protocol (non-negotiable)

1. Before every commit run `rm -f .git/hooks/*`. The hooks directory must stay
   empty so that no process can ever append a trailer to a commit message.
2. Commit exclusively with `git commit --no-verify -s -m "<type>(<scope>): <subject>"`.
   The sign-off produced by `-s` is the only trailer ever permitted.
3. Never add co-author, generated-by, tool-attribution, or any other trailer.
   If one appears, rewrite the commit before pushing.
4. Conventional commit types: `feat`, `fix`, `perf`, `refactor`, `docs`,
   `test`, `ci`, `build`, `chore`. A breaking change appends `!` to the type
   and a `BREAKING CHANGE:` footer explaining the migration.
5. Keep history linear. Rebase onto `main` before opening a pull request and
   squash-merge once approved.
6. Commit messages, code comments, and documentation are written in strict,
   idiomatic English.

## 3. Global Directory Hierarchy Rule

Never create single-child nested directories anywhere in the repository
(`.github/`, `Docs/`, `IyanZign/`, `Core/`, `Scripts/`). Every parent
directory must contain direct top-level files alongside its subdirectories so
that hosting interfaces never collapse folder paths such as `.github/workflows`
or `Docs/assets` into a single clickable breadcrumb.

- Before creating a directory, confirm it will contain at least one file and
  that its parent will still contain at least one direct file.
- Never create a directory whose only child is another directory.
- The continuous integration pipeline enforces this rule on every pull
  request; a violation fails the governance check.

## 4. Module Integration Rule

When integrating a core engine from an external source:

1. Preserve the proven native module layout and architecture intact. Do not
   flatten, rename, or reorganize internal directory structures that working
   runtime paths depend on.
2. Sanitize every identifier, user-visible string, and piece of branding into
   `IyanZign` (`IyanZign*` type prefixes, `com.iyanzign.app` bundle
   identifiers, `iyanzign://` URL schemes, `group.com.iyanzign.app` groups).
3. Verify that every runtime path, resource lookup, and module boundary still
   resolves after sanitization before merging.
4. Record the integration in `CHANGELOG.md` and `Docs/ARCHITECTURE.md`.

## 5. Zero-Footprint Rule

- Strict, idiomatic English only.
- Zero external project names apart from the Apple platforms, language, and
  toolchain this product targets.
- Zero upstream fork mentions: never reference the origin, lineage, or
  provenance of integrated code.
- Zero automated-tool attribution in commits, comments, documentation, or
  release notes.

## 6. Swift 6 and Strict Concurrency

- Compile in the Swift 6 language mode with `SWIFT_STRICT_CONCURRENCY = complete`.
- Prefer value types, actors, and structured concurrency (`async`/`await`,
  child tasks, task groups).
- Isolate user interface state with `@MainActor`; isolate shared mutable state
  in actors.
- No `Task.detached`, no synchronous dispatch barriers, and no
  `nonisolated(unsafe)` without a trailing justification comment.
- Every value crossing an isolation boundary is `Sendable`; no global mutable
  state anywhere in the codebase.

## 7. Testing

- Every behavioral change ships with tests; new code carries at least eighty
  percent line coverage.
- Tests run on an iOS simulator and on macOS in continuous integration.
- Tests never touch the network, the keychain, or real user data.

## 8. Pull Requests and Continuous Integration

- Work on a feature branch, never directly on `main`.
- Fill in every section of the pull request template.
- Required checks: governance, lint, iOS build, macOS build, tests.
- Applying the `auto-merge` label enables automatic squash-merge once every
  required check is green.

## 9. Releases

- `VERSION` holds the semantic version `MAJOR.MINOR.PATCH` and is the single
  source of truth for every build.
- Pushing the tag `v<VERSION>` runs `stable.yml`: archive, export,
  `Scripts/validate_ipa.py`, `SHA256SUMS`, generated release notes, and the
  GitHub Release.
- `release-verify.yml` independently re-validates every published release.
- `CHANGELOG.md` gains a `## [<VERSION>]` section before the tag is pushed.

## 10. Security

- Never commit secrets, certificates, provisioning profiles, or keystores.
- Report vulnerabilities according to `SECURITY.md`.
- Dependency updates arrive through the automated dependency workflow and are
  reviewed like any other pull request.

## 11. Documentation

- Keep `README.md`, `Docs/ARCHITECTURE.md`, `Docs/INSTALLATION.md`, and
  `CHANGELOG.md` current with every change that alters behavior.
- Documentation is published from the `Docs/` directory to the project site.
