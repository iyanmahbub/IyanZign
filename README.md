<div align="center">

<img src="Docs/assets/logo.svg" alt="IyanZign" width="84" height="84">

# IyanZign

**A precision-crafted native application for Apple platforms.**
Built from first principles in Swift 6, engineered for longevity, released as free software.

[![Version](https://img.shields.io/badge/version-1.0.0--beta.1-18181b?style=flat-square&labelColor=18181b)](./Config/VERSION)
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

Every line is written in strict, idiomatic English; every commit follows the structured protocol; every release is validated twice before it reaches a user.

## Development Roadmap

The roadmap is executed in order. Each step lands as a reviewable pull request with its own documentation and tests.

- [x] **1. Establish project governance, brand identity, and CI/CD automation pipelines** — standards, licensing, security policy, repository scripts, reusable build workflow, and the full set of automation pipelines.
- [x] **2. Scaffold the Swift 6 application targets** — iOS, iPadOS, and macOS targets sharing one core, compiled in the Swift 6 language mode with strict concurrency checking.
- [x] **3. Integrate the core engine modules** — native module layouts preserved intact, identifiers and branding sanitized into IyanZign, runtime paths verified.
- [x] **4. Ship the signed release pipeline end to end** — archive, export, notarization, validation, checksums, generated notes, and independent verification.
- [x] **5. Publish the documentation site and update feed** — installation guides, architecture references, and the in-app update feed.
- [x] **6. Harden and release 1.0** — security review, accessibility audit, performance budgets, and the first stable release.

## Project Layout

```
IyanZign/
├── .cursorrules              # Agent-facing engineering standards
├── .gitattributes            # Normalized text and binary handling
├── .gitignore                # Build products, credentials, and local state
├── .swiftlint.yml            # Swift 6 lint and concurrency rules
├── AGENTS.md                 # Authoritative engineering and release protocol
├── LICENSE                   # GNU GPL-3.0
├── Makefile                  # Build, test, governance, and release automation
├── README.md                 # This document
├── project.yml               # XcodeGen targets and build settings
├── IyanZign.xcodeproj        # Generated project opened by Xcode
├── IyanZign.xcworkspace      # Workspace entry point for Xcode and CI
├── Config/
│   ├── VERSION               # Single source of truth for the release version
│   └── cursorrules           # Synchronized agent-facing standards
├── IyanZignApp/              # SwiftUI application target
│   ├── App/                  # Scene entry, tab shell, onboarding, deep links
│   ├── DesignSystem/         # Tokens, components, and feedback primitives
│   ├── Features/
│   │   ├── Home/             # Command center, import orb, expiry ribbon
│   │   ├── Discover/         # Catalog sections, news, and app detail
│   │   ├── Search/           # Unified source and catalog search
│   │   ├── Sources/          # Feed management, health, QR, and sharing
│   │   ├── Library/          # Installed apps, pending tray, containers
│   │   ├── Studio/           # Preflight, package inspector, tweak vault
│   │   ├── Certificates/     # Vault, wallet cards, connectivity console
│   │   └── Settings/         # Appearance, Security, Signing, Sources,
│   │                         # Automation, Notifications, Connectivity,
│   │                         # Backup, Diagnostics, and About
│   ├── Models/               # Observable catalog and credential state
│   ├── Services/             # Catalog, download, signing, and transfer
│   └── Storage/              # App paths, catalog snapshots, credential vault
├── IyanZignCore/             # Native engine framework
│   ├── MachO/                # Mach-O images, slices, and bundle facts
│   ├── CodeSign/             # CodeDirectory, CMS, X.509, profiles, archives
│   ├── SandboxRuntime/       # Virtual installs, isolation, and JIT support
│   ├── DeviceLink/           # Pairing, installation, portal, and tunnel
│   ├── Backup/               # Sealed .izbackup archives
│   └── Support/
│       ├── Diagnostics/      # Structured diagnostics and failure context
│       ├── Cryptography/    # DER, digests, and keychain primitives
│       ├── BinaryCodec/      # Bounds-checked binary reader and writer
│       └── Networking/       # HTTP transport, sockets, and retry policy
├── IyanZignShared/           # App Group contract used by every extension
├── Extensions/
│   ├── IyanZignWidget/       # Home and Lock Screen widgets
│   ├── IyanZignIntents/      # App Intents extension
│   ├── IyanZignTunnel/       # Packet tunnel provider
│   └── IyanZignShare/        # Share-sheet intake
├── Resources/
│   ├── Assets.xcassets/      # Light, dark, tinted, clear, and macOS icons
│   ├── Entitlements/         # One property list per signed target
│   └── default-sources.json  # Audited catalog endpoint list
├── IyanZignTests/
│   ├── CoreTests/            # Engine unit tests
│   ├── AppTests/             # Application model tests
│   └── UITests/              # Launch and tab smoke suite
├── Docs/
│   ├── assets/logo.svg       # Master vector mark
│   ├── feeds/                # apps, catalogs, releases, and Sparkle feeds
│   ├── website/              # Portal, PWA shell, and bootstrappers
│   ├── ARCHITECTURE.md       # System design and module boundaries
│   ├── INSTALLATION.md       # Installation and verification guide
│   └── CHANGELOG.md          # Release history
├── Scripts/                  # Python 3.11+, standard library only
└── .github/
    ├── dependabot.yml
    ├── pull_request_template.md
    ├── ISSUE_TEMPLATE/
    └── workflows/            # Build, release train, portal, and maintenance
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
| `make feeds`                                        | Regenerate `Docs/feeds/releases.json` and `Docs/feeds/appcast.xml`   |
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
| [`Config/cursorrules`](Config/cursorrules)                | The same standards in agent-facing form                 |
| [`CONTRIBUTING.md`](.github/CONTRIBUTING.md)          | Workflow, style, tests, and pull request expectations   |
| [`SECURITY.md`](.github/SECURITY.md)                  | Supported versions, reporting, and hardening commitments |
| [`CODE_OF_CONDUCT.md`](.github/CODE_OF_CONDUCT.md)    | Community standards and enforcement                     |
| [`Docs/CHANGELOG.md`](Docs/CHANGELOG.md)                | Notable changes per version                             |
| [`Docs/ARCHITECTURE.md`](Docs/ARCHITECTURE.md) | Layers, identifiers, concurrency, and pipelines        |

## Security & License

**Security.** Vulnerabilities are reported privately as described in [`SECURITY.md`](.github/SECURITY.md). Only the latest tagged release and the `main` branch receive security fixes. Every published package ships with a `SHA256SUMS` file and is verified twice: once during the release pipeline and once independently after publication.

**License.** IyanZign is free software released under the **GNU General Public License v3.0**. You can redistribute it and/or modify it under the terms of the license as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. It is distributed in the hope that it will be useful, but without any warranty; without even the implied warranty of merchantability or fitness for a particular purpose. See [`LICENSE`](LICENSE) for the full text.

## Disclaimer

IyanZign is an independent project designed, developed, and maintained solely by **Iyan Mahbub**. It is not affiliated with, endorsed by, or sponsored by Apple Inc. or any other company, and it receives no funding from any organization. Apple, macOS, iOS, iPadOS, Xcode, and Swift are trademarks of Apple Inc. The software is provided on an "as is" basis; the maintainer accepts no liability for any damage or data loss arising from its use.

<div align="center">

<sub>Built with care, one commit at a time.</sub>

</div>
