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
| Owner and maintainer  | The owner of the `origin` remote, reached as `<owner>@users.noreply.github.com` |
| Repository            | The `origin` remote (`git remote get-url origin`)                      |
| Default branch        | `main`                                                                 |
| License               | GNU GPL-3.0 (see `LICENSE`)                                            |
| Language              | Swift 6 language mode, strict concurrency checking enabled             |

## 2. Commit Protocol (non-negotiable)

1. Before every commit run `rm -f .git/hooks/*`. The hooks directory must stay
   empty so that no process can ever append a trailer to a commit message.
2. Before every commit run `make identity`, which derives `user.name` and the
   noreply `user.email` from `git remote get-url origin` (or
   `GITHUB_REPOSITORY_OWNER` in automation). A username or an address is never
   written into a command, a document, or a configuration file. The shell
   equivalent of the target is:

   ```sh
   owner="${GITHUB_REPOSITORY_OWNER:-$(git remote get-url origin | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#/[^/]*$##')}"
   owner_id="$(gh api "users/$owner" --jq .id 2>/dev/null)"
   name="$(gh api "users/$owner" --jq .name 2>/dev/null)"
   git config user.name "${name:-$owner}"
   git config user.email "${owner_id:+$owner_id+}$owner@users.noreply.github.com"
   ```

3. Commit exclusively with a structured message, in one command, and never
   with `-s`, `--signoff`, `--trailer`, or `-t`:

   ```sh
   rm -f .git/hooks/*
   make identity
   git commit --no-verify -m "<type>(<scope>): <summary>" -m "- what changed
   - why it changed
   - how it was verified"
   ```

   On a single line the second `-m` takes `$'- what changed\n- why it changed\n- how it was verified'`.
   The equivalent target is `make commit MSG="<type>(<scope>): <summary>"
   BODY="- what changed\n- why it changed\n- how it was verified"`.
4. Message structure (enforced by `Scripts/preflight_check.py` for every
   commit in scope and for every pull request description): line one is the
   Conventional Commit title `<type>(<scope>): <summary>`; line two is
   blank; the body is two to five concise `- ` bullets explaining what
   changed and why, and nothing else. `Signed-off-by`, `Co-authored-by`,
   `Acked-by`, `Reviewed-by`, `Generated-by`, and every other
   `Token: value` trailer are prohibited. A breaking change appends `!` to
   the type and explains the migration in a bullet.
5. Pull request descriptions follow the same structure: a Conventional
   Commit title and two to five bullets. `pull-request.yml` validates the
   description; `ci-automerge.yml` re-validates it and, once every check is
   green and the `automerge` label is present, runs
   `gh pr merge --squash --delete-branch --subject "<title>" --body
   "<bullets>"`, so `main` keeps a linear history of atomic, structured
   commits whose subjects carry no pull request number.
6. Before every push run `python3 Scripts/preflight_check.py` (or
   `make preflight`) and fix every finding until it exits `0`. A push with a
   failing preflight is prohibited.
7. Conventional commit types: `feat`, `fix`, `perf`, `refactor`, `docs`,
   `test`, `ci`, `build`, `chore`.
8. Keep history linear. Rebase onto `main` before opening a pull request and
   squash-merge once approved.
9. Commit messages, code comments, and documentation are written in strict,
   idiomatic English.

## 2a. Dynamic Owner and Repository Identity Rule

- The owner name, username, and repository slug are derived, never hardcoded,
  in `AGENTS.md`, `.cursorrules`, `Makefile`, `Scripts/`, and
  `.github/workflows/`. Workflows use `${{ github.repository_owner }}`,
  `${{ github.repository_owner_id }}`, `${{ github.repository }}`, and
  `${{ github.server_url }}`; scripts and `Makefile` variables read
  `git remote get-url origin` or `GITHUB_REPOSITORY_OWNER`; the author name
  and noreply address follow the same derivation (`make identity`). A change
  of username or repository name therefore applies everywhere automatically.
- Documentation elsewhere (`README.md`, `Docs/`, `SECURITY.md`,
  `CODE_OF_CONDUCT.md`) may carry literal URLs. When the owner or the
  repository name changes, run `python3 Scripts/rebrand_repo.py --owner
  NEW_OWNER --repo NEW_REPO --owner-id OWNER_ID` (or `make rebrand
  NEW_OWNER=... NEW_REPO=...`) to rewrite every URL, badge, slug, and
  noreply address in one pass, then run the preflight.
- Renaming the GitHub owner or the repository synchronizes the whole
  repository automatically. On every push to `main` and on every
  same-repository pull request, the `repository-sync` job of
  `pull-request.yml` compares `${{ github.repository }}` with the identity
  referenced by `README.md` and `Docs/` (`python3 Scripts/rebrand_repo.py
  --check`). When they differ it runs `python3 Scripts/rebrand_repo.py`, which
  rewrites every clone, SSH, and Pages URL, status badge, `<meta
  name="repository">` tag, fallback slug, and (when the owner id is known)
  noreply address, then commits the result to the branch with a structured,
  trailer-free message under the owner-derived identity. No username or slug
  is ever written into the workflow.
- `Scripts/preflight_check.py` fails when any of the protected files names
  the owner literally, when a commit in scope carries a trailer, and when a
  configured noreply address belongs to a different owner than the origin
  remote.

## 3. Global Directory Hierarchy Rule

Never create single-child nested directories anywhere in the repository
(`.github/`, `Docs/`, `IyanZign/`, `IyanZignCore/`, `IyanZignShared/`, `Scripts/`). Every parent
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
- Zero origin hints: no link to another repository, no clone instruction for
  one, and no tool credited for the content; `origin_hints` in
  `Scripts/preflight_check.py` enforces it.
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
- The pull request title is a Conventional Commit title and the description
  is two to five concise bullets (what changed and why); both are validated
  by the preflight and become the squash commit message.
- The `pull-request.yml` workflow (Pull Request) runs the preflight suite,
  governance, repository identity synchronization, lint, iOS build, macOS
  build, and tests; its status badge is the repository health indicator in
  `README.md`.
- Required checks: preflight, governance, lint, iOS build, macOS build, tests.
- `issue-triage.yml` applies the `automerge` label to every pull request when
  it opens or changes, so `ci-automerge.yml` is armed by default; removing the
  label holds a change back.
- `ci-automerge.yml` runs `gh pr merge --squash --delete-branch` with
  `--subject "$PR_TITLE"` and `--body "$PR_BODY"` once every check is green and
  the description passes the structured-message validation, so a merged commit
  carries no pull request number and reads as a direct, human-authored commit.
- The thirteen workflows are named after their purpose: `_build-and-package`,
  `pull-request`, `ci-diagnostics`, `ci-automerge`, `nightly-snapshot`,
  `release-tag`, `release-attestation`, `pages-deploy`, `core-integration`,
  `catalog-sync`, `storage-audit`, `issue-triage`, and `issue-lifecycle`.
  Never delete a workflow; rename it and update every `uses:`, `workflow_run`,
  badge, and document reference in the same change.
- `storage-audit.yml` runs in strict Non-Destructive Audit Mode: it reports
  on releases, tags, workflow runs, branches, artifacts, and caches and never
  deletes any of them.

## 9. Releases

- `VERSION` holds the semantic version `MAJOR.MINOR.PATCH` and is the single
  source of truth for every build.
- Pushing the tag `v<VERSION>` runs `release-tag.yml`: archive, export,
  `Scripts/validate_ipa.py`, `SHA256SUMS`, generated release notes, and the
  GitHub Release.
- `release-attestation.yml` independently re-validates every published release.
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
