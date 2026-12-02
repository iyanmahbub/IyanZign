# Changelog

All notable changes to **IyanZign** will be documented in this file.

## [Unreleased]
- Made the tab bar five customizable destinations — Discover, Sources, Library, Certificates, and Settings — with persisted order, per-tab visibility, and a floor of two tabs.
- Added the Certificates pass: import a PKCS #12 archive or a provisioning profile, read the facts with the engine, and keep the material in the keychain.
- Added the Zero-Origin-Hint preflight check, which rejects links to another repository, clone instructions for one, and tool attribution.
- Restructured the repository to the target-symmetric layout: `IyanZign/` for the application, `IyanZignCore/` for the engine, `IyanZignShared/` for the App Group contract, and one directory per extension.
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
