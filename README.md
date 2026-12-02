<div align="center">

<img src="Docs/assets/logo.svg" alt="IyanZign" width="84" height="84">

# IyanZign

**A precision-crafted native application for Apple platforms.**
Built from first principles in Swift 6, engineered for longevity, released as free software.

[![Version](https://img.shields.io/badge/version-0.1.0-18181b?style=flat-square&labelColor=18181b)](./VERSION)
[![License](https://img.shields.io/badge/license-GPL--3.0-18181b?style=flat-square&labelColor=18181b)](./LICENSE)
[![Platforms](https://img.shields.io/badge/platforms-iOS%20%C2%B7%20iPadOS%20%C2%B7%20macOS-18181b?style=flat-square&labelColor=18181b)](Docs/INSTALLATION.md)
[![Swift](https://img.shields.io/badge/swift-6.0-18181b?style=flat-square&labelColor=18181b)](Docs/ARCHITECTURE.md)
[![Pull Request](https://img.shields.io/github/actions/workflow/status/iyanmahbub/IyanZign/pull-request.yml?style=flat-square&label=build&labelColor=18181b&color=18181b)](https://github.com/iyanmahbub/IyanZign/actions/workflows/pull-request.yml)
[![Documentation](https://img.shields.io/badge/docs-online-18181b?style=flat-square&labelColor=18181b)](https://iyanmahbub.github.io/IyanZign/)

[Documentation](https://iyanmahbub.github.io/IyanZign/) · [Releases](https://github.com/iyanmahbub/IyanZign/releases) · [Installation](Docs/INSTALLATION.md) · [Architecture](Docs/ARCHITECTURE.md)

</div>

---

## About

IyanZign is a native application for iPhone, iPad, and Mac with a single codebase, a strict concurrency model, and an automated path from commit to signed release. It is designed, developed, and maintained by one independent engineer who believes that software should be small, legible, and built to last.

Every line is written in strict, idiomatic English; every commit is signed off by its author; every release is validated twice before it reaches a user.

## Development Roadmap

The roadmap is executed in order. Each step lands as a reviewable pull request with its own documentation and tests.

- [x] **1. Establish project governance, brand identity, and CI/CD automation pipelines** — standards, licensing, security policy, repository scripts, reusable build workflow, and the full set of automation pipelines.
- [x] **2. Scaffold the Swift 6 application targets** — iOS, iPadOS, and macOS targets sharing one core, compiled in the Swift 6 language mode with strict concurrency checking.
- [x] **3. Integrate the core engine modules** — native module layouts mirrored intact, identifiers and branding sanitized into IyanZign, runtime paths verified.
- [ ] **4. Ship the signed release pipeline end to end** — archive, export, notarization, validation, checksums, generated notes, and independent verification.
- [ ] **5. Publish the documentation site and update feed** — installation guides, architecture references, and the in-app update feed.
- [ ] **6. Harden and release 1.0** — security review, accessibility audit, performance budgets, and the first stable release.

## Project Layout

```
IyanZign/
├── project.yml               # XcodeGen spec: targets, entitlements, URL scheme, document types
├── AGENTS.md                 # Authoritative engineering standards
├── CHANGELOG.md              # Notable changes, newest first
├── CODE_OF_CONDUCT.md        # Community standards
├── CONTRIBUTING.md           # How to propose and land changes
├── LICENSE                   # GNU GPL-3.0
├── Makefile                  # Build, lint, test, release, and governance targets
├── README.md                 # This document
├── SECURITY.md               # Vulnerability reporting and hardening commitments
├── VERSION                   # Single source of truth for the marketing version
├── .cursorrules              # Agent-facing copy of the engineering standards
├── .swiftlint.yml            # Swift 6 lint configuration with concurrency rules
├── Docs/                     # Published documentation site
│   ├── ARCHITECTURE.md       # System design, concurrency model, pipelines
│   ├── INSTALLATION.md       # Platform requirements and install guidance
│   ├── index.html            # Portal document and design tokens
│   ├── bootstrap.js          # Portal runtime: releases, signer, enrollment, feeds
│   ├── install.sh            # macOS and Linux one-line installer
│   ├── install.ps1           # Windows one-line installer
│   ├── appcast.xml           # Update feed, maintained by Scripts/sync_feeds.py
│   ├── releases.json         # Release feed, maintained by Scripts/sync_feeds.py
│   └── assets/
│       └── logo.svg          # Brand mark
├── IyanZign/                 # Application target
│   ├── App/                  # Scene entry point, tab shell, deep-link routing, link and QR builders
│   ├── Features/             # Home, Discover, Search, Sources, Library, Studio, Certificates, Settings
│   ├── Models/               # Observable catalog, credential, signing, and runtime state
│   ├── Services/             # Feed reader, downloader, direct-link resolver, local transfer server, Spotlight index, engine adapters
│   └── Resources/            # Asset catalog and the curated starter sources
├── IyanZignCore/             # Engine framework
│   ├── CoreModule.swift      # Framework identity
│   ├── CoreBridge.h          # Inline C surface
│   ├── Support/              # Errors, diagnostics, binary codec, DER, digests, HTTP, sockets, Keychain
│   ├── Network/              # Pairing, lockdown, file service, installation, anisette, portal, quotas
│   ├── Signer/               # Mach-O, CodeDirectory, identities, CMS, profiles, OCSP, archives
│   ├── Runtime/              # Virtual installations, bundle rewriting, isolated defaults and Keychain
│   ├── Tunnel/               # Loopback packet tunnel, relay, provider
│   ├── JIT/                  # Developer image mounting, debug server, healer
│   └── Backup/               # Sealed .izbackup export and import
├── IyanZignShared/           # App Group contract shared by the app and every extension
│   ├── AppGroupStore.swift   # Group identifier, snapshot, and the share-sheet inbox for files and links
│   └── SharedModels.swift    # Codable, Sendable records that cross a process boundary
├── Extensions/
│   ├── IyanZignWidget/       # WidgetKit extension: library, link, and inbox state
│   ├── IyanZignIntents/      # App Intents for signing, JIT, and the package inbox
│   ├── IyanZignTunnel/       # Packet tunnel provider
│   └── IyanZignShare/        # Share sheet extension
├── Resources/
│   └── Entitlements/         # One property list per signed target
├── IyanZignTests/            # XCTest suites for the core framework
├── IyanZignUITests/          # XCUITest launch and tab smoke suite
├── Scripts/                  # Repository tooling (Python 3.11+, standard library only)
│   ├── preflight_check.py    # Every repository policy check, run before every push
│   ├── rebrand_repo.py       # Rewrites the hosting identity across docs and tooling
│   ├── release_notes.py      # Conventional commits to Markdown release notes
│   ├── sync_feeds.py         # GitHub Releases to documentation feeds
│   └── validate_ipa.py       # Package, identity, signature, and profile validation
└── .github/
    ├── dependabot.yml        # Automated dependency updates
    ├── pull_request_template.md
    ├── ISSUE_TEMPLATE/
    │   ├── bug_report.yml
    │   └── feature_request.yml
    └── workflows/            # Thirteen workflows, each named after its purpose
        ├── _build-and-package.yml  # Shared build, test, lint, archive, export, validate
        ├── pull-request.yml        # Preflight, governance, identity sync after a rename, lint, builds, tests
        ├── ci-diagnostics.yml      # Repairs style failures and re-runs flakes once
        ├── ci-automerge.yml        # Squash-merges labelled pull requests once every check is green
        ├── nightly-snapshot.yml    # Nightly builds with tests and tracking issues
        ├── release-tag.yml         # Tag to signed release with notes and checksums
        ├── release-attestation.yml # Independent verification of published releases
        ├── pages-deploy.yml        # Documentation site deployment
        ├── core-integration.yml    # Core engine module synchronization and sanitization
        ├── catalog-sync.yml        # Labels, invariants, links, and health report
        ├── storage-audit.yml       # Non-destructive audit of releases, tags, runs, artifacts, caches
        ├── issue-triage.yml        # Type, area, breaking, and size labels
        └── issue-lifecycle.yml     # Stale issue and pull request management
```

## Building from Source

### Prerequisites

| Tool            | Minimum | Purpose                                    |
| --------------- | ------- | ------------------------------------------ |
| macOS           | 15.0    | Build host for every Apple target          |
| Xcode           | 16.0    | Compiler, simulators, signing, and archive |
| Swift toolchain | 6.0     | Swift 6 language mode                      |
| Python          | 3.11    | Repository scripts                         |
| Git             | 2.40    | Version control, structured commits       |
| SwiftLint       | 0.57    | Style and concurrency linting              |
| XcodeGen        | 2.38    | Generates `IyanZign.xcodeproj` from `project.yml` |

### Clone and verify

```bash
git clone https://github.com/iyanmahbub/IyanZign.git
cd IyanZign
make setup      # prints toolchain versions and clears the git hooks directory
make project    # generates IyanZign.xcodeproj from project.yml
make help       # lists every target
```

### Common targets

| Command                                             | Effect                                                   |
| --------------------------------------------------- | -------------------------------------------------------- |
| `make lint`                                         | SwiftLint in strict mode (zero warnings tolerated)       |
| `make format`                                       | Apply automatic style fixes                              |
| `make build` / `make build-macos`                   | Debug builds for iOS (and iPadOS) / macOS                |
| `make test`                                         | Run the test plan on an iOS simulator                    |
| `make archive`                                      | Produce a signed Release archive                         |
| `make export EXPORT_OPTIONS=path/to/ExportOptions.plist` | Export the archive into an installable package     |
| `make validate`                                     | Validate exported packages against repository policy    |
| `make notes`                                        | Generate release notes from conventional commits        |
| `make feeds`                                        | Regenerate `Docs/releases.json` and `Docs/appcast.xml`   |
| `make governance`                                   | Verify version, changelog, hooks, and history hygiene    |
| `make clean`                                        | Remove every build product                               |

### Commit discipline

Every commit follows the protocol defined in [`AGENTS.md`](AGENTS.md): a Conventional Commit title, a blank line, and two to five bullets explaining what changed and why — never a trailer.

```bash
rm -f .git/hooks/*
make identity                                   # user.name and user.email from the origin remote
git commit --no-verify -m "feat(scope): describe the change" -m "- what changed
- why it changed
- how it was verified"
```

or equivalently `make commit MSG="feat(scope): describe the change" BODY="- what changed\n- why it changed\n- how it was verified"`. Pull request descriptions follow the same structure and become the squash commit message through `gh pr merge --squash --delete-branch`, so `main` keeps a linear history of atomic commits.

## Governance

| Document                                      | Scope                                                   |
| --------------------------------------------- | ------------------------------------------------------- |
| [`AGENTS.md`](AGENTS.md)                      | Authoritative engineering standards                     |
| [`.cursorrules`](.cursorrules)                | The same standards in agent-facing form                 |
| [`CONTRIBUTING.md`](CONTRIBUTING.md)          | Workflow, style, tests, and pull request expectations   |
| [`SECURITY.md`](SECURITY.md)                  | Supported versions, reporting, and hardening commitments |
| [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md)    | Community standards and enforcement                     |
| [`CHANGELOG.md`](CHANGELOG.md)                | Notable changes per version                             |
| [`Docs/ARCHITECTURE.md`](Docs/ARCHITECTURE.md) | Layers, identifiers, concurrency, and pipelines        |

## Security & License

**Security.** Vulnerabilities are reported privately as described in [`SECURITY.md`](SECURITY.md). Only the latest tagged release and the `main` branch receive security fixes. Every published package ships with a `SHA256SUMS` file and is verified twice: once during the release pipeline and once independently after publication.

**License.** IyanZign is free software released under the **GNU General Public License v3.0**. You can redistribute it and/or modify it under the terms of the license as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. It is distributed in the hope that it will be useful, but without any warranty; without even the implied warranty of merchantability or fitness for a particular purpose. See [`LICENSE`](LICENSE) for the full text.

## Disclaimer

IyanZign is an independent project designed, developed, and maintained solely by **Iyan Mahbub**. It is not affiliated with, endorsed by, or sponsored by Apple Inc. or any other company, and it receives no funding from any organization. Apple, macOS, iOS, iPadOS, Xcode, and Swift are trademarks of Apple Inc. The software is provided on an "as is" basis; the maintainer accepts no liability for any damage or data loss arising from its use.

<div align="center">

<sub>Built with care, one commit at a time.</sub>

</div>
