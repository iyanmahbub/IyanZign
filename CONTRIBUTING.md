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

1. Run `rm -f .git/hooks/*` before every commit so that no local hook can
   append anything to a commit message.
2. Run `make identity` before every commit. It derives `user.name` and the
   noreply `user.email` from `git remote get-url origin` (or
   `GITHUB_REPOSITORY_OWNER` in automation); a username or an address is never
   written into a command, a document, or a configuration file.
3. Commit with `git commit --no-verify -m "<type>(<scope>): <subject>"`.
   Never pass `-s`, `--signoff`, `--trailer`, or `-t`.
4. No commit trailers of any kind: no `Signed-off-by`, no `Co-authored-by`,
   no `Acked-by`, no `Generated-by`, no other `Token: value` footer. The
   trailing paragraph of a message must never have that shape.
5. Run `make preflight` (or `python3 Scripts/preflight_check.py`) before every
   push and fix every finding until it exits `0`. The same suite runs in the
   pull request workflow, rejects any commit in the pull request that carries
   a trailer, and fails the build on any finding.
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
2. Update `CHANGELOG.md` under `## [Unreleased]` for any user-visible change.
3. Update `Docs/ARCHITECTURE.md` or `Docs/INSTALLATION.md` when behavior or
   layout changes.
4. Open the pull request against `main` and complete every section of the
   template.
5. Confirm that the preflight, governance, lint, iOS build, macOS build, and
   test checks are green.
6. Apply the `auto-merge` label if you want the change squash-merged
   automatically once every required check passes.

## Releases

- `VERSION` is the single source of truth for the marketing version.
- `CHANGELOG.md` must contain a `## [<VERSION>]` section before a tag is
  pushed.
- Pushing `v<VERSION>` triggers the stable pipeline: archive, export,
  validation, checksums, generated release notes, and the GitHub Release.

## Questions

Open an issue with the `question` label for anything that is not a bug report
or a feature request. Security concerns follow `SECURITY.md` instead.
