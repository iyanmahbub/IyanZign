<div align="center">

<img src="Docs/assets/logo.svg" alt="IyanZign" width="96" height="96">

# IyanZign

**Sign, clone, and run native iOS apps directly on your iPhone, iPad, and Mac — no computer, no limits, zero telemetry.**
Built from first principles in Swift 6, engineered for longevity, released as free software.

[![Version](https://img.shields.io/badge/version-1.0.0--beta.1-18181b?style=flat-square&labelColor=18181b)](./Config/VERSION)
[![License](https://img.shields.io/badge/license-GPL--3.0-18181b?style=flat-square&labelColor=18181b)](./LICENSE)
[![Platforms](https://img.shields.io/badge/platforms-iOS%20%C2%B7%20iPadOS%20%C2%B7%20macOS-18181b?style=flat-square&labelColor=18181b)](Docs/INSTALLATION.md)
[![Swift](https://img.shields.io/badge/swift-6.0-18181b?style=flat-square&labelColor=18181b)](Docs/ARCHITECTURE.md)
[![Pull Request](https://img.shields.io/github/actions/workflow/status/iyanmahbub/IyanZign/pull-request.yml?style=flat-square&label=build&labelColor=18181b&color=18181b)](https://github.com/iyanmahbub/IyanZign/actions/workflows/pull-request.yml)
[![Documentation](https://img.shields.io/badge/docs-online-18181b?style=flat-square&labelColor=18181b)](https://iyanmahbub.github.io/IyanZign/)

[Web Portal](https://iyanmahbub.github.io/IyanZign/) · [Latest Release](https://github.com/iyanmahbub/IyanZign/releases) · [Installation](Docs/INSTALLATION.md) · [Architecture](Docs/ARCHITECTURE.md)

</div>

---

## About

IyanZign is a native application for iPhone, iPad, and Mac with a single codebase, a strict concurrency model, and an automated path from commit to signed release. It is designed, developed, and maintained by one independent engineer who believes that software should be small, legible, and built to last.

Every line is written in strict, idiomatic English; every commit follows the structured protocol; every release is validated twice before it reaches a user.

<table>
  <tr>
    <td align="center" width="25%"><strong>No Computer</strong><br><sub>On-device signing, pairing, and background renewal.</sub></td>
    <td align="center" width="25%"><strong>Virtual Containers</strong><br><sub>Isolated multiple instances, each with its own sandbox.</sub></td>
    <td align="center" width="25%"><strong>Curated Catalogs</strong><br><sub>Deduplicated feeds behind one merged catalog.</sub></td>
    <td align="center" width="25%"><strong>Zero Telemetry</strong><br><sub>Local keys, no tracking, verifiable builds.</sub></td>
  </tr>
</table>

## Features

<table>
  <tr>
    <td width="33%" valign="top">
      <h3>On-Device Native Signer</h3>
      <p>Builds Mach-O CodeDirectory hashes, CMS signatures, and entitlements in Swift 6, with live OCSP checks and SHA-256 package verification.</p>
    </td>
    <td width="33%" valign="top">
      <h3>Isolated Virtual Containers</h3>
      <p>Runs multiple instances of an application side by side, each with its own bundle identity, defaults suite, container, and keychain group.</p>
    </td>
    <td width="33%" valign="top">
      <h3>Command Center &amp; Studio</h3>
      <p>An expiry countdown with one-tap renewal, a central import orb, the pre-flight modifier, package inspection, and batch tweak injection.</p>
    </td>
  </tr>
  <tr>
    <td width="33%" valign="top">
      <h3>Curated Sources &amp; Global Search</h3>
      <p>Merged feeds, Bundle-ID deduplication with source and version switching, QR and clipboard intake, and one search over every surface.</p>
    </td>
    <td width="33%" valign="top">
      <h3>Account Vault &amp; Wireless Bridge</h3>
      <p>Biometric protection over stored accounts, provisioning failover, a loopback tunnel and local install server, just-in-time activation, and local network intake.</p>
    </td>
    <td width="33%" valign="top">
      <h3>Settings &amp; System Extensions</h3>
      <p>Domain settings, OLED and Liquid Glass appearances, English and Bangla with right-to-left support, widgets, Live Activities, intents, and the share sheet.</p>
    </td>
  </tr>
</table>

**Reliability, end to end.** Every surface that can fail has a defined recovery:

- **Floating search capsule** with `All`, `Apps`, `Sources`, `Library`, and `Certificates` pills, so a query scopes itself instead of scanning everything.
- **Pre-flight checks** inspect the package, profile, and entitlements before a single binary is touched; **isolated batches** keep one failure from cancelling its neighbours.
- **Resumable downloads** continue across interruptions, **storage pre-checks** refuse a job the device cannot finish, and **cache cleanup** reclaims temporary packages after they are no longer needed.
- **Certificate renewal fallback** re-signs against the next available identity, and **diagnostics redaction** strips account, device, and path details from anything you choose to share.
- **Release train** publishes the exact artefact once and promotes it through Dev, Nightly, Beta, Release Candidate, and Stable; **multi-appearance icons**, **SBOMs**, and **SLSA provenance** travel with every release.

<details>
<summary><strong>View All Feature Categories (In-Detail)</strong></summary>

### 1. Native On-Device Signing Engine (Swift 6)
- Mach-O reading and rewriting for thin and universal images, including `arm64e`, with load-command growth inside existing header padding.
- CodeDirectory construction with page hashes, special slots, entitlements, DER entitlements, requirements, and CMS detached signatures from the platform keychain.
- `CodeResources` seals, nested ordering from the deepest dylib outward, stale-signature removal, and profile validation before any binary is touched.
- Signed Apple OCSP checks that report `Valid`, `Revoked`, `Unknown`, and `Unchecked`, with warn, block, and allow policies.

### 2. Isolated Virtual Containers &amp; App Cloning
- One runtime actor installs a package into its own directory, rewrites the bundle identity and URL schemes, and creates a matching data container.
- Each installation receives its own defaults suite, keychain access group, and environment, so two copies never read or write the same data.
- Clone, rename, expose, and remove operations, with a file browser, a resource HUD, and a picture-in-picture overlay for the running copy.

### 3. Unified Home Command Center &amp; First-Run Onboarding
- Expiry ribbon for applications inside their last two days, with a single renewal action across the whole library.
- Central import orb, direct-link bar, pending-signing tray, update card, and recently updated row.
- A first-run pass that explains the certificate, the runtime, and the source list before the first install.

### 4. Fixed Five-Destination Shell &amp; Library Manager
- `Discover`, `Home`, `Library`, `Certificates`, and `Settings` keep one order on iPhone, iPad, and Mac, with a three-column split view and keyboard shortcuts on the Mac.
- The library separates signed, downloaded, and imported packages, and shows expiry, minimum operating system, downgrade warnings, and staged progress.
- An activity ledger records every outcome, and cleanup removes orphaned containers without touching a live installation.

### 5. Resilient Downloads &amp; Direct-Link Resolution
- Background transfers survive a lock screen, a network handover, and a force-quit, and resume from stored resume data when the server honors byte ranges.
- SHA-256 verification runs before a package reaches the signer, and the report states whether the digest matched a published value.
- The resolver recognises package links, feed links, and identity links, and every accepted link has an equivalent QR code.

### 6. Store-Grade Discover &amp; Version Intelligence
- Featured carousel, section ordering, category counts, a news feed, and a recently updated shelf.
- One detail screen per application with a zoomable screenshot gallery, release notes, size, build number, and the sources that carry it.
- Source switching and version switching live beside the install control, so a user can choose an older build without leaving the screen.

### 7. Merged Sources &amp; Unified Global Search
- Source intake by address, clipboard, QR code, and document import, with health badges, cached snapshots, and per-source retry.
- Duplicate applications collapse by Bundle ID while keeping every source, every release, and every screenshot.
- A floating search capsule covers catalog applications, library copies by display name and Bundle ID, sources, and signing certificates, with filter pills for each family.

### 8. Pre-Flight Studio, Package X-Ray &amp; Tweak Vault
- Pre-flight editing of display name, Bundle ID, version, build number, icon artwork, design compatibility, and document sharing, with a live preview.
- Package inspection of property lists, entitlements, frameworks, architectures, encryption flags, and hashes, and stripping options for unused resources.
- Tweak attachment with dependency handling, weak-load injection for optional libraries, and saved presets for repeatable jobs.

### 9. Account Vault &amp; Wireless Device Bridge
- Up to five Apple ID slots with biometric protection, session recovery, and two-factor continuation.
- Provisioning with SRP-6a authentication, isolated per-server machine identity state, matching request headers, endpoint benchmarking, and failover.
- Developer certificate and profile issuance, App ID quota recycling, and profile generation for the requested device.

### 10. Binary Codec, ASN.1, DER &amp; Lockdown Engine
- Bounds-checked big-endian and little-endian readers and writers behind one API.
- DER parsing and encoding for certificates, CMS structures, OCSP requests, and provisioning profiles.
- Pairing records, the multiplexed device connection, lockdown sessions, the file service, and the installation proxy.

### 11. Background Auto-Renewal &amp; Smart Automation
- Renewal schedules from hourly to daily, with Wi-Fi-only and night-window rules that the scheduler honors.
- Skip and hold actions, a per-application and per-source update toggle, an Update All pass, and a recent-updates history.
- Renewal self-healing that repairs an expired local certificate before it reaches the device.

### 12. Local Network Intake &amp; Encrypted Backup
- A local HTTP endpoint and a WebDAV drop for packages arriving from another device on the same network.
- AES-GCM sealed `.izbackup` archives that carry certificates, credentials, feeds, and application containers.
- Restores validate the header, the salt, and the password before anything is written.

### 13. Domain Settings &amp; In-App Developer Tools
- Appearance, updates, signing, security, sources, notifications, connectivity, backup, diagnostics, and about, each with its own screen.
- Certificate pinning preference, signing presets, a guided server setup, log export, and self-update.
- Storage preflight before every write, cache cleanup, and a redacted support bundle that never carries a private key or a password.

### 14. Design System, Haptics &amp; Bilingual Accessibility
- Light, Dark, OLED, Tinted, and Liquid Glass appearances over one token set.
- Dynamic Type across every screen, VoiceOver labels on every control, and right-to-left layouts for Arabic and other right-to-left languages.
- English and Bangla copy, monospaced digits for every count, version, and digest, and concise state labels instead of a spinner without context.

### 15. System Extensions &amp; Platform Integration
- Widgets, Live Activities, App Intents, a packet tunnel provider, and a share extension that accepts files and web links.
- Shortcuts actions for refresh, import, and renewal, and device-link and local install entry points.
- A background transfer session shared by downloads and update checks.

### 16. Web Portal &amp; Five-Stage Release Pipeline
- A first-party portal with an installation hub, a source explorer, a local package verifier, and offline support.
- Dev, Nightly, Beta, Release Candidate, and Stable channels, with build-once promotion of the exact published package.
- Multi-appearance adaptive icons, SHA-256 checksums, SBOMs, and provenance attestations attached to every release.

</details>

## Project Layout

<details>
<summary><strong>View Full Project Layout</strong></summary>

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

</details>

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
| `make feeds`                                        | Regenerate the portal release, catalog, and appcast feeds |
| `make icons`                                        | Render the adaptive icon family and the PWA icons        |
| `make release-beta` / `release-rc` / `release-stable` | Promote the release train to the next channel          |
| `make rollback TARGET_VERSION=vX.Y.Z`               | Restore a published version as the active release        |
| `make governance`                                   | Verify version, changelog, hooks, and history hygiene    |
| `make clean`                                        | Remove every build product                               |

### Commit discipline

Every commit follows the protocol defined in [`AGENTS.md`](AGENTS.md): a Conventional Commit title, a blank line, and two to five bullets explaining what changed and why — never a trailer.

```bash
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
