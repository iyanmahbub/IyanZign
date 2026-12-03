# Contributing to IyanZign

Thank you for investing your time in IyanZign. This document explains how to
set up a working environment, how changes must be prepared, and how they are
reviewed and merged. `AGENTS.md` is the authoritative standards document; this
guide is the practical companion to it.

## Prerequisites

| Tool            | Minimum   | Purpose                                   |
| --------------- | --------- | ----------------------------------------- |
| macOS           | 15.0      | Build host for every Apple target         |
| Xcode           | 16.0      | Compiler, simulators, signing, archiving  |
| Swift toolchain | 6.0       | Swift 6 language mode, strict concurrency |
| Python          | 3.11      | Repository scripts and release tooling    |
| Git             | 2.40      | Version control, trailer-free commits     |
| SwiftLint       | 0.57      | Style and concurrency linting             |

## Getting Started

1. Fork the repository and clone your fork.
2. Run `make setup` to verify the toolchain and clear the local hooks directory.
3. Run `make help` to list every available target.
4. Create a branch named after the change: `feat/<topic>`, `fix/<topic>`,
   `docs/<topic>`, `ci/<topic>`, or `chore/<topic>`.

## Commit Protocol

The commit protocol is mandatory and is verified in continuous integration.

1. Never rely on a commit hook. Every commit is created with `--no-verify`, so
   no local hook can append anything to a message, and the preflight rejects
   any trailer after the fact. Leave `.git/hooks` untouched.
2. Run `make identity` before every commit. It derives `user.name` and the
   noreply `user.email` from `git remote get-url origin` (or
   `GITHUB_REPOSITORY_OWNER` in automation); a username or an address is never
   written into a command, a document, or a configuration file.
3. Commit with a structured message in one command:

   ```sh
   make identity
   git commit --no-verify -m "<type>(<scope>): <summary>" -m "- what changed
   - why it changed
   - how it was verified"
   ```

   or `make commit MSG="<type>(<scope>): <summary>" BODY="- what changed\n- why it changed\n- how it was verified"`.
   Never pass `-s`, `--signoff`, `--trailer`, or `-t`.
4. Message structure, validated by the preflight for every commit and for the
   pull request description: a Conventional Commit title, a blank line, then
   two to five concise `- ` bullets explaining what changed and why, and
   nothing else. No `Signed-off-by`, `Co-authored-by`, `Acked-by`,
   `Generated-by`, or any other `Token: value` trailer. A breaking change
   appends `!` to the type and explains the migration in a bullet.
5. Run `make preflight` (or `python3 Scripts/preflight_check.py`) before every
   push and fix every finding until it exits `0`. The same suite runs in the
   pull request workflow, validates every commit in the pull request and the
   description itself, and fails the build on any finding.
6. Use conventional commit types: `feat`, `fix`, `perf`, `refactor`, `docs`,
   `test`, `ci`, `build`, `chore`.
7. Write messages and comments in strict, idiomatic English.

## Repository Rules

### Directory hierarchy

Never create a directory whose only child is another directory. Every parent
directory must contain direct top-level files alongside its subdirectories so
that folder paths are never collapsed by hosting interfaces.

### Module integration

When bringing in a core engine, keep its native module layout and architecture
intact. Sanitize identifiers and branding into `IyanZign` without breaking
runtime paths, and document the integration in `Docs/ARCHITECTURE.md`.

### Zero footprint

No external project names, no upstream fork mentions, and no automated-tool
attribution anywhere in the repository.

## Code Style

- Swift 6 language mode with strict concurrency checking enabled.
- Isolate user interface state with `@MainActor` and shared mutable state in
  actors; cross isolation boundaries only with `Sendable` values.
- No `Task.detached`, no synchronous dispatch barriers, and no
  `nonisolated(unsafe)` without a trailing justification comment.
- SwiftLint runs in strict mode: `make lint` must pass with zero warnings.
- Run `make format` before committing to apply automatic fixes.
- Maximum line length is 120 characters; maximum function body length is 60
  lines.

## Tests

- Every behavioral change ships with a test that fails without the change.
- New code carries at least eighty percent line coverage.
- Run `make test` locally; continuous integration repeats the run on an iOS
  simulator and on macOS.

## Pull Requests

1. Rebase your branch onto `main` so history stays linear.
2. Update `Docs/CHANGELOG.md` under `## [Unreleased]` for any user-visible change.
3. Update `Docs/ARCHITECTURE.md` or `Docs/INSTALLATION.md` when behavior or
   layout changes.
4. Open the pull request against `main` with a Conventional Commit title and
   a description of two to five concise bullets; `ci-automerge.yml` passes both
   to `gh pr merge --squash --delete-branch --subject "<title>" --body
   "<bullets>"` after every check is green, so the merged subject carries no
   pull request number.
5. Confirm that the preflight, governance, lint, iOS build, macOS build, and
   test checks are green.
6. The `automerge` label is applied automatically to every pull request, so
   the change is squash-merged once every required check passes. Remove the
   label to hold a change back.

## Releases

- `Config/VERSION` is the single source of truth for the marketing version.
- `Docs/CHANGELOG.md` must contain a `## [<VERSION>]` section before a tag is
  pushed.
- Pushing `v<VERSION>` triggers the stable pipeline: archive, export,
  validation, checksums, generated release notes, and the GitHub Release.

## Questions

Open an issue with the `question` label for anything that is not a bug report
or a feature request. Security concerns follow `SECURITY.md` instead.
