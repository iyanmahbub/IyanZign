# Changelog

All notable changes to **IyanZign** will be documented in this file.

## [Unreleased]

- Added a certificate health summary: a four-state verdict derived from certificate expiry, revocation, and profile expiry, drawn as labelled rings on the Certificates screen, in Settings, and on a dedicated health screen.
- Added the top-right update indicator and account avatar to the primary destinations, plus a floating progress pill that reports queued, downloading, and signing work from any screen.
- Added self-heal: a revoked, expired, or replaced signing identity now triggers re-signing of the affected applications from the stored package, or a redownload of the same release when the package is gone, with a visible schedule and a manual run.
- Restyled Settings with coloured SF Symbol tiles and an accessible label per row, and expanded the string catalog from 19 to 72 keys with Bengali translations.
- Replaced destructive git-hook deletion with a non-destructive policy: commits use `--no-verify`, every message is validated by the preflight, and the hooks directory is reported and never modified.
- Moved the YAML check onto a real parser when one is available (PyYAML or js-yaml), so indentation and duplicate-key defects fail the preflight instead of passing a structural scan.
- Made tag builds diagnosable: compiler errors are annotated before log tails, the Xcode project generation is checked and reported, and build logs upload when a job fails.
- Added a preflight check that every workflow `steps` and `needs` output reference has a producer, after it found the signed build never writing the channel it later reads.
- Added explicit source ordering: the source list can be rearranged, the order is stored as a rank that survives relaunch, and records written before ranks existed keep their insertion order.
- Added `Scripts/artifact_naming.py` and a preflight check that keep the tag, the marketing version, and the channel suffixes (`-Dev-N`, `-Nightly-YYYY.MM.DD`) in one spelling.
- Gated feed synchronization on the published release being the newest tag, and made the feed generator withhold any release without an installable `.ipa` and a SHA-256 digest.
- Made release promotion refuse to create a tag until the corresponding GitHub release exists and every asset carries a digest.

## [1.0.0-beta.1] - 2026-12-02
- Added the generated icon family: Light, Dark, Tinted monochrome, Clear, and the full macOS set, plus the portal PWA icons.
- Added a five-stage release train with build-once promotion of the exact signed package, rollback to any prior tag, workflow-dispatch dry runs, and a native macOS build beside every iOS build.
- Added the curated catalog audit: the shipped source list is rebuilt from a reviewed endpoint set, de-duplicated by normalized URL, and validated before it reaches the portal.
- Added the on-device installer and its shell profile hook, which verify a package digest before staging it for the importer, and the short-lived binary fallback in both bootstrappers.
- Marked the alpha, nightly, and dev channels as internal: the app exposes Stable and Beta only, and the portal mirrors that split in its settings drawer.
- Added the interactive release portal with a live release strip, a three-track installation hub (a seven-step on-device wizard, a one-command Shortcuts path, a terms-gated direct install, and a companion handoff), a four-appearance iPhone simulator, persistent appearance/channel/language settings, a category-filtered catalog explorer, deep-link QR codes, a local SHA-256 verifier, an offline shell, and six localized layouts including right-to-left.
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
- Fixed the shell at five destinations — Discover, Home, Library, Certificates, and Settings — in one stable order on iPhone, iPad, and Mac, with keyboard shortcuts on the Mac and no per-tab customization to drift between releases.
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
