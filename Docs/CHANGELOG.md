# Changelog

All notable changes to **IyanZign** will be documented in this file.

## [Unreleased]

## [1.0.0-beta.1] - 2026-12-02
- Added the complete release train: Dev, Nightly, Beta, Release Candidate, and Stable channels with build-once promotion, rollback targets, versioned unsigned fallback packages, universal macOS disk images, checksums, SBOM, and provenance.
- Added the generated icon family: Light, Dark, Tinted monochrome, Clear, and the full macOS set, plus the portal PWA icons.
- Added the interactive release portal with a four-screen simulator, persistent appearance/channel/language settings, searchable 84-catalog explorer, setup wizard, deep-link QR codes, local SHA-256 verifier, offline shell, and localized right-to-left layout.
- Added release-channel selection, automatic renewal scheduling, update discovery, and CryptoKit package verification under Settings.
- Added the What’s New sheet and the Legal & Privacy sheet with GNU GPL-3.0 terms, zero telemetry, and allowlisted support-bundle ZIP export.
- Added the Home command center with an expiring-certificate ribbon, a unified import orb, a floating search pill, one-tap install, and an onboarding pass.
- Added Discover section ordering, a recently-updated row, and the source news feed, plus a full application detail sheet with a screenshot gallery and version switching.
- Added source management depth: per-source health badges, hide and reveal, clipboard and QR-code import, and a single-source catalog sheet with sharing.
- Added local Wi-Fi and WebDAV transfer, a Spotlight indexer, and a direct-link resolver that recognises packages, feeds, and beta invitations.
- Added the Studio preflight inspector, package X-ray, and tweak vault with weak-link injection so an optional library can be absent without blocking launch.
- Added virtual container management with isolated duplication, a file browser, signing presets, a resource HUD, and a floating picture-in-picture dock.
- Added the account vault and wallet certificate cards, the tunnel console with just-in-time activation, and per-application update detection.
- Extended the extensions: the widget reports the library, link, and inbox state; the intents report the inbox; the share sheet accepts web links as well as files.
- Made the tab bar five customizable destinations — Discover, Sources, Library, Certificates, and Settings — with persisted order, per-tab visibility, and a floor of two tabs.
- Added the Certificates pass: import a PKCS #12 archive or a provisioning profile, read the facts with the engine, and keep the material in the keychain.
- Added the Zero-Origin-Hint preflight check, which rejects links to another repository, instructions to fetch one, and tool attribution.
- Restructured the repository into a monorepo: `IyanZignApp` for the application, `IyanZignCore` for the engine (`MachO`, `CodeSign`, `SandboxRuntime`, `DeviceLink`, `Backup`, `Support`), `IyanZignShared` for the App Group contract, and `Extensions` for one directory per extension. Tests live under `IyanZignTests/CoreTests`, `IyanZignTests/AppTests`, and `IyanZignTests/UITests`; configuration lives under `Config/`, and the portal and feeds live under `Docs/website` and `Docs/feeds`.
- Integrated the native core engine into `IyanZignCore`: wireless pairing and installation, developer portal client, anisette v3 with live failover, App ID quota recycling, Mach-O signing with CMS and OCSP, permanent CoreTrust export, and `.dylib`/`.deb` injection.
- Added the virtual runtime for side-by-side installations with isolated containers, defaults, and Keychain groups, plus the loopback packet tunnel and the developer image healer that enables just-in-time compilation in one tap.
- Added AES-GCM sealed `.izbackup` archives for certificates, credentials, feeds, and application containers, wired into `iyanzign://` deep links and the `.izbackup` document type.
- Added the XcodeGen specification, entitlements, app and extension entry points, and XCTest coverage for the signing engine, runtime, tunnel, healer, and backup format.
- Extended the rename automation so the display name in `project.yml` and the author identity reported by the GitHub API follow an owner or repository rename.
- Initial project architecture, governance rules, and CI/CD automation pipelines.
- Published portal with live release resolution, a zero-upload PKCS #12 signer, a device enrollment profile, and an interactive package feed builder.
- One-line macOS, Linux, and Windows installers that verify the package digest and install over a paired device link.
- Installation and architecture documentation for over-the-air deployment, pairing, cellular refresh, and the distribution plane.
- Automatic squash-merge for every pull request through the `automerge` label, with a merge subject that carries the title alone and never a pull request number.

[Unreleased]: https://github.com/iyanmahbub/IyanZign/compare/v1.0.0-beta.1...HEAD
[1.0.0-beta.1]: https://github.com/iyanmahbub/IyanZign/releases/tag/v1.0.0-beta.1
