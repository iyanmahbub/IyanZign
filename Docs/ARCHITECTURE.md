# IyanZign Architecture

This document describes how IyanZign is structured, the principles that keep
it small and legible, and the automation that carries a commit from a laptop
to a verified release. It is the reference for every contributor and for the
agent-facing standards in `AGENTS.md`.

## Design Principles

1. **One codebase, three platforms.** iPhone, iPad, and Mac are built from the
   same sources with platform-specific layers kept deliberately thin.
2. **Correctness by construction.** The Swift 6 language mode with strict
   concurrency checking is enabled everywhere; isolation mistakes are compile
   errors, not runtime surprises.
3. **Proven modules stay intact.** Core engines are integrated with their
   native layout preserved. Identifiers and branding are sanitized into
   IyanZign without moving a single runtime path.
4. **Every release is verified twice.** The release pipeline validates what it
   exports, and an independent workflow re-validates what was published.
5. **Zero footprint.** Strict, idiomatic English; no external project names,
   no lineage claims, and no automated-tool attribution.
6. **Credentials stay on the device.** Signing identities, passwords, and
   provisioning profiles are processed in the browser and on the installation
   host. No server component exists to receive them.
7. **Zero origin hints.** The repository links only to itself and credits no
   tool for its content. The rule is enforced by the `origin_hints` preflight
   check, which exempts only the license text.

## Product Identifiers

| Identifier          | Value                    | Purpose                                            |
| ------------------- | ------------------------ | -------------------------------------------------- |
| Bundle identifier   | `com.iyanzign.app`       | App identity across iOS, iPadOS, and macOS         |
| URL scheme          | `iyanzign://`            | Deep links and inter-application routing           |
| App Group           | `group.com.iyanzign.app` | Shared container for extensions and widgets        |
| Release version     | `Config/VERSION` file           | Full semantic version, including any prerelease suffix; `CFBundleShortVersionString` uses the numeric core and `IyanZignReleaseVersion` carries the full value |
| Build number        | commit count             | `CFBundleVersion`, derived by the build pipeline   |

## Layering

```
┌──────────────────────────────────────────────────────────────────────────┐
│  IyanZignApp/  Application target                                     │
│  App, Features, Models, Services, and Resources; SwiftUI scenes, routing,  │
│  one observable state object (@MainActor)                                  │
├──────────────────────────────────────────────────────────────────────────┤
│  Extensions/       Widget, Intents, Tunnel, and Share targets              │
│  Read the App Group container through IyanZignShared and call the same     │
│  engine API as the application                                             │
├──────────────────────────────────────────────────────────────────────────┤
│  IyanZignShared/   Cross-process contract                                 │
│  App Group identifier, the shared snapshot, and the share-sheet inbox      │
├──────────────────────────────────────────────────────────────────────────┤
│  IyanZignCore/     Engine framework                                       │
│  Support, MachO, CodeSign, SandboxRuntime, DeviceLink, and Backup modules; the   │
│  framework is the only place a binary format or a device socket is touched │
├──────────────────────────────────────────────────────────────────────────┤
│  Platform          Swift 6 runtime                                        │
│  Actors, structured concurrency, App Group container, URL routing         │
└──────────────────────────────────────────────────────────────────────────┘
```

Dependencies point downward only. The application layer depends on
`IyanZignCore`; the framework never imports application types. Platform services
are reached through small protocols so that every layer can be tested in
isolation, and the tunnel, healer, and image mounter are injected rather than
constructed inside the views.

### Core Engine Modules

| Module      | Responsibility                                                                                        |
| ----------- | ----------------------------------------------------------------------------------------------------- |
| `Support/`  | Failure type and codes; `Diagnostics/` holds structured events, `Cryptography/` holds DER, digests, and Keychain helpers, `BinaryCodec/` holds the bounds-checked reader and writer, and `Networking/` holds HTTP, sockets, and retry policy |
| `DeviceLink/` | Pairing records, mux and lockdown clients, file service, installation proxy, anisette client with multi-server failover, developer portal client, App ID quota ledger |
| `CodeSign/` | Mach-O parsing and rewriting, CodeDirectory construction, X.509 and PKCS#12 identities, CMS detached signatures, provisioning profiles, OCSP, ZIP archives, library injection, and the signing engine |
| `SandboxRuntime/` | Virtual installations: bundle identity rewriting, per-application containers, isolated defaults and Keychain groups, dynamic payload loading |
| `DeviceLink/Tunnel/` | Loopback packet tunnel: configuration, network settings, TCP relay, checksums, and the Network Extension provider |
| `SandboxRuntime/JIT/` | Developer disk image and cryptex mounting, debug server session, and the healer that sequences them |
| `Backup/`   | AES-GCM sealed `.izbackup` archives for certificates, credentials, feeds, and containers                  |

### Extension Targets

| Target            | Kind                | Point identifier                        |
| ----------------- | ------------------- | --------------------------------------- |
| `IyanZignWidget`  | WidgetKit           | `com.apple.widgetkit-extension`         |
| `IyanZignIntents` | App Intents         | `com.apple.appintents-extension`        |
| `IyanZignTunnel`  | Packet tunnel       | `com.apple.networkextension.packet-tunnel` |
| `IyanZignShare`   | Share sheet         | `com.apple.share-services`              |

Every extension declares its own `PACKET_TUNNEL`-style point, links
`IyanZignShared`, and is built with `APPLICATION_EXTENSION_API_ONLY`.

Every module throws `IZError` with a stable code instead of returning a
placeholder: the engine either completes the operation or names the boundary
that refused it.

Distribution is a fourth plane that touches the package but never the code:

```
┌──────────────────────────────────────────────────────────────────────────┐
│  Distribution plane                                                      │
│  Static portal (Docs/website/index.html, Docs/website/bootstrap.js, Docs/website/portal.js)         │
│  Installer bootstrappers (Docs/website/install.sh, Docs/website/install.ps1)               │
│  Release feeds (Docs/feeds/apps.json, Docs/feeds/releases.json, Docs/feeds/appcast.xml)       │
│  Catalog explorer feed (Docs/feeds/catalogs.json) and offline shell (PWA)         │
└──────────────────────────────────────────────────────────────────────────┘
```

The plane consumes one versioned artifact, `IyanZign-<version>.ipa`, and one digest. It has no
access to application internals, no server component, and no stored secret.

## Directory Layout

| Path               | Contents                                                                  |
| ------------------ | ------------------------------------------------------------------------- |
| `project.yml`      | XcodeGen specification for every target; the project file is generated from it |
| `IyanZignApp/` | Application target: `App/`, `DesignSystem/`, `Features/` (Home, Discover, Search, Sources, Library, Studio, Certificates, and Settings with ten domain folders), `Models/`, `Services/`, `Storage/` |
| `IyanZignCore/`    | Engine framework: `CoreModule.swift`, `CoreBridge.h`, `MachO/`, `CodeSign/`, `SandboxRuntime/`, `DeviceLink/`, `Backup/`, and `Support/` with `Diagnostics/`, `Cryptography/`, `BinaryCodec/`, and `Networking/` |
| `IyanZignShared/`  | App Group contract: `AppGroupStore.swift` and `SharedModels.swift`         |
| `Extensions/`      | `IyanZignWidget/`, `IyanZignIntents/`, `IyanZignTunnel/`, `IyanZignShare/` |
| `Resources/` | Asset catalog, app icons, curated sources, and `Entitlements/` with one property list per signed target |
| `IyanZignTests/CoreTests/`   | XCTest suites for the engine modules                                       |
| `IyanZignTests/AppTests/` | Application model, release, and integrity tests                                  |
| `IyanZignTests/UITests/` | XCUITest launch and tab smoke suite                                        |
| `Scripts/`         | Python release tooling: notes, feeds, package validation                   |
| `Docs/`            | Published portal, installer bootstrappers, guides, and generated feeds     |
| `.github/`         | Issue templates, pull request template, Dependabot, and workflows          |

Every parent directory holds direct files next to its subdirectories. A
directory whose only child is another directory is a governance violation and
fails continuous integration.

## Module Boundaries

The repository uses the following layout directly:

1. `IyanZignApp/` holds SwiftUI scenes, feature modules, observable models,
   services, and local storage. The application target does not implement
   binary formats or device transports.
2. `IyanZignCore/` owns every binary and transport boundary. Its public module
   surface is `CoreModule.swift`; `CoreBridge.h` exposes the C boundary.
3. `IyanZignShared/` holds only values shared with extensions, and each target
   in `Extensions/` consumes that contract without reaching into application
   state.
4. Resources live outside source directories in `Resources/`, and tests mirror
   the source split under `IyanZignTests/`.
5. `project.yml` names exactly these paths, so moving a directory always updates
   the project specification and its documentation in the same change.

## Concurrency Model

- The Swift 6 language mode is mandatory; `SWIFT_STRICT_CONCURRENCY` is
  `complete` for every target.
- User interface state is isolated to `@MainActor`. Shared mutable state lives
  in actors. Work is structured: `async`/`await`, child tasks, and task groups.
- Values crossing isolation boundaries are `Sendable`. Global mutable state is
  prohibited.
- `Task.detached`, synchronous dispatch barriers, and `nonisolated(unsafe)`
  are lint errors unless a trailing comment justifies them.

## Data and Identity

- Shared storage lives in the App Group container
  (`group.com.iyanzign.app`) so the application, widgets, and extensions read
  and write the same data.
- Deep links are routed through `iyanzign://` by a single router in the
  application layer; no feature parses URLs on its own.
- The bundle identifier `com.iyanzign.app` is set by the build pipeline and
  validated in every exported package by `Scripts/validate_ipa.py`.

## Distribution Surface

The published site is a static document set with no server component. Every
capability runs in the browser or on the installation host, which keeps
credentials out of every third-party system.

```
Docs/
├── index.html      Redirect to the release portal
├── assets/         Brand mark used by the icon pipeline
├── feeds/
│   ├── apps.json       Subscription catalog
│   ├── catalogs.json   Curated explorer index
│   ├── appcast.xml     Update feed
│   └── releases.json   Channel-aware release feed
└── website/
    ├── index.html      Portal document, design tokens, and sections
    ├── install.sh      macOS and Linux bootstrapper
    ├── install.ps1     Windows bootstrapper
    ├── bootstrap.js    Identity, releases, signer, enrollment, feeds
    ├── portal.js       Simulator, catalogs, wizard, verifier, settings, QR, offline
    ├── sw.js           Offline shell service worker
    ├── manifest.json   PWA manifest
    └── assets/         Brand mark and PWA icons
```

### Portal Runtime

`bootstrap.js` is a single dependency-free module with clearly separated
stages:

| Stage                | Responsibility                                                                 |
| -------------------- | ------------------------------------------------------------------------------ |
| Repository identity  | Resolve `owner/repository` from `window.location`, then `<meta name="repository">` |
| Release resolution   | Read the latest release from the GitHub REST API, prefer the asset digest, fall back to `SHA256SUMS` |
| Presentation         | Tabs, copy actions, status regions, and the adaptive light and dark palette      |
| Local signer         | DER reader, PKCS #12 parser, X.509 reader, archive inspector, manifest writer    |
| Device enrollment    | Property-list payload generation and browser-readable device facts              |
| Feed tooling         | `apps.json` builder, validator, and decoder                                     |

`portal.js` extends the page without changing the zero-upload boundary: an
interactive four-screen simulator, a searchable catalog explorer fed by
`catalogs.json`, an installer setup wizard, deep-link QR codes generated by a
first-party encoder, a Web Crypto integrity vault, persistent theme, channel
and language settings, and a service worker for offline reading. The portal is
available in English, বাংলা, Español, العربية with right-to-left layout,
日本語, and Français.

Identity resolution never trusts a hardcoded slug when the hosting environment
answers first:

```js
hostname === "github.com" && segments.length >= 2   → segments[0]/segments[1]
hostname.endsWith(".github.io")                     → owner from host, repository from path
otherwise                                           → <meta name="repository">
```

Because the slug is derived at runtime, a repository rename or transfer needs no
change to the published document. The portal rewrites repository links, the
installer commands, and every release URL from the resolved slug.

### Cryptographic Boundary

The signer implements the verification and packaging path in the page:

| Layer                     | Implementation                                                        |
| ------------------------- | --------------------------------------------------------------------- |
| DER reader                | Bounded reader that rejects indefinite lengths and trailing bytes      |
| PKCS #12 KDF              | SHA-1 key derivation with password, salt, and iteration handling       |
| PBES2                     | PBKDF2 with HMAC-SHA-1/224/256/384/512, AES-128/192/256-CBC            |
| Legacy PKCS #12 PBE       | RC4, RC2-CBC (40 and 128 bit effective keys), and triple-DES-CBC       |
| Integrity                 | HMAC-SHA-1 and HMAC-SHA-256 over the authenticated safe                |
| X.509                     | Subject, issuer, validity, key algorithm, and extension summary        |
| Provisioning profile      | Embedded property list, team, devices, entitlements, expiration        |
| Package archive           | ZIP central directory walk and `Info.plist` extraction                 |

All primitives that the platform provides come from Web Crypto. The block
ciphers that Web Crypto does not expose are implemented in the module and are
exercised against reference vectors. The password-derived key is never written
to storage, never logged, and never transmitted.

Trust boundaries are explicit:

- The page has no upload endpoint and makes no request that carries file
  content.
- Decryption failures are reported as password or damage, never as a partial
  result.
- Manifest generation is separated from verification so that the manifest can
  be inspected before it is published.
- The device inspector profile reports only to the endpoint the operator
  supplies.

### Installer Contract

Both bootstrappers implement one contract:

1. Resolve the repository, from the rendered slug, `origin`, or a parameter.
2. Resolve the release: the latest tag, or the tag given by the operator.
3. Download the release `.ipa` and compute its SHA-256 digest.
4. Compare the digest with the release asset digest, or with `SHA256SUMS`.
5. Request or validate the device pairing record.
6. Install the verified package, or print the exact command that does.
7. Keep the verified package when installation cannot proceed.

Each step is idempotent and each failure is terminal for that step: a checksum
mismatch deletes the download instead of retrying with a different asset. The
same contract is covered by the validation rules in `Scripts/validate_ipa.py`
for the package itself.

### Publishing and Identity Substitution

`pages-deploy.yml` publishes `Docs` unchanged except for one build-time step:
`__REPOSITORY__` is replaced with `${{ github.repository }}` and `__VERSION__`
with the contents of `Config/VERSION` in the two installer scripts. The published
bootstrappers therefore always target the repository that served them, while the
checked-in copies remain repository-agnostic and resolve the slug from `origin`.

## Build and Release Pipelines

| Workflow                    | Trigger                              | Responsibility                                                            |
| --------------------------- | ------------------------------------ | ------------------------------------------------------------------------- |
| `_build-and-package.yml`    | Called by other workflows            | Generate the project from `project.yml`, resolve version and project root, lint, build, test, archive, export, validate, checksum, notarize, upload |
| `pull-request.yml`          | Push to `main`, pull request         | Preflight suite, governance (version, changelog, hierarchy, structured commit messages and description), automatic repository identity synchronization after a rename, iOS and macOS builds with tests |
| `ci-diagnostics.yml`        | Pull Request failed                  | Apply automatic formatting and push once, otherwise re-run failed jobs once |
| `ci-automerge.yml`          | `automerge` label, Pull Request success | Validate the description, then `gh pr merge --squash --delete-branch` |
| `nightly-snapshot.yml`      | Nightly schedule                     | Debug builds with tests for both platforms; tracking issue on failure    |
| `release-tag.yml`           | Tag `v<VERSION>`                     | Verify tag and changelog, Release builds, export, validate, notes, checksums, publish |
| `release-attestation.yml`   | Release published                    | Download assets as a user would, verify checksums, validate packages and metadata |
| `pages-deploy.yml`          | Changes under `Docs/`                | Regenerate feeds and deploy the documentation site                       |
| `core-integration.yml`     | Weekly schedule or manual            | Mirror, sanitize, and verify core engine modules in a pull request       |
| `catalog-sync.yml`          | Weekly schedule                      | Labels, invariants, documentation links, health report                   |
| `storage-audit.yml`         | Monthly schedule or manual           | Non-destructive audit of releases, tags, branches, runs, artifacts, and caches |
| `issue-triage.yml`          | Pull request activity                | Type, area, breaking-change, size, and `automerge` labels                 |
| `issue-lifecycle.yml`       | Daily schedule                       | Mark and close stale issues and pull requests                           |

The status badge in `README.md` tracks `pull-request.yml`, the workflow every
other automation keys on by name.

### Workflow Output Contract

The preflight resolves every `steps.X.outputs.Y` and `needs.X.outputs.Y`
reference in every workflow. A step must write the key it publishes, either
with `echo "key=value"` or the multiline `key<<EOF` form; a job that calls a
reusable workflow may only expose outputs the reusable workflow declares; and a
step that calls an action may only expose outputs listed for that action. A
reference without a producer yields an empty string at run time and fails
silently, so it fails the preflight instead.

### Repository Identity and Preflight

No workflow hardcodes the hosting identity. Automated commits carry
`${{ github.repository_owner }}` and
`${{ github.repository_owner_id }}+${{ github.repository_owner }}@users.noreply.github.com`;
release links and API paths are built from `${{ github.repository }}` and
`${{ github.server_url }}`. Scripts and the `Makefile` derive the owner and
slug from `git remote get-url origin`, so a transfer or rename of the
repository needs no workflow change.

Documentation carries literal URLs, and a rename synchronizes them
automatically. The `repository-sync` job of `pull-request.yml` runs on every
push to `main` and on same-repository pull requests: it compares
`${{ github.repository }}` with the identity the documentation still
references (`Scripts/rebrand_repo.py --check`), and when they differ it runs
`Scripts/rebrand_repo.py`, which rewrites every repository, SSH, and Pages URL,
status badge, `<meta name="repository">` tag, and fallback slug, then commits
the result as a structured, trailer-free commit under the owner-derived
identity.

`Scripts/preflight_check.py` is the single policy gate. It validates the
semantic version, the changelog header, the Global Directory Hierarchy Rule,
YAML structure and expression contexts of every workflow, workflow references
(local `uses:` paths, `workflow_run` subscriptions, status badges), Python and
shell syntax, Markdown links, the zero-footprint rule, structured commit
messages (Conventional Commit title, blank line, two to five bullets, no
trailers; the same rule validates pull request descriptions), dynamic identity (no literal owner in workflows, `AGENTS.md`,
`Config/cursorrules`, `Makefile`, or `Scripts/`; a configured noreply address
belongs to the origin owner), and the absence of active git hooks. `make preflight`
runs it locally; the governance job of `pull-request.yml` runs it on every
change and fails the build on any finding. `storage-audit.yml` complements it
in strict Non-Destructive Audit Mode: it inventories what has aged past the
threshold and never deletes a release, tag, branch, workflow run, log,
artifact, or cache.

### Runner Selection

macOS jobs run on Intel runners (`macos-15-intel`) by default because the arm64
image pool is the one GitHub flags for long queue times under high demand;
Intel runners build arm64 device binaries identically. The `MACOS_RUNNER`
repository variable overrides the label for every macOS job without a code
change, and the reusable build workflow also accepts a per-call `runner` input.

### Release Flow

```
Docs/CHANGELOG.md section + Config/VERSION bump
        │
        ▼
git tag v<VERSION>  ──►  release-tag.yml
                           │  verify tag == Config/VERSION, changelog present, reachable from main
                           │  Release build + tests (iOS, macOS)
                           │  archive ──► export ──► validate_ipa.py ──► SHA256SUMS ──► notarize (macOS)
                           │  release_notes.py ──► GitHub Release
                           ▼
                 release-attestation.yml  ──►  download ──► checksums ──► validate_ipa.py ──► metadata
                                                  │
                                                  ▼
                     sync-feeds (only when the tag is the newest publishable release)
                                                  │
                                                  ▼
                                   pages-deploy.yml updates the portal from Docs/
```

Promotion never rebuilds. `release_train.py promote` refuses to write
`Config/VERSION` or create a tag until `gh release view` confirms the release
exists, is not a draft, contains an `.ipa`, and every asset carries a
`sha256:` digest. `--skip-publish-check` is the only way past that gate and is
never used by automation.

`Scripts/artifact_naming.py` is the single spelling for names:

| Channel  | Tag                 | Package name                              |
| -------- | ------------------- | ----------------------------------------- |
| dev      | `v0.1.0`            | `IyanZign-v0.1.0-Dev-12.ipa`              |
| nightly  | `v0.1.0`            | `IyanZign-v0.1.0-Nightly-2026.12.03.ipa`  |
| beta     | `v0.1.0-beta.1`     | `IyanZign-v0.1.0-beta.1.ipa`              |
| rc       | `v0.1.0-rc.1`       | `IyanZign-v0.1.0-rc.1.ipa`                |
| stable   | `v0.1.0`            | `IyanZign-v0.1.0.ipa`                     |

The preflight compares the tag, `project.yml`'s `MARKETING_VERSION`, and every
`version-suffix` a workflow passes against this module, so a name that the
release train cannot place fails before a build starts.

### Feed Safety

`Scripts/sync_feeds.py` fails closed. A release enters `apps.json`,
`releases.json`, or `appcast.xml` only when it is published, is not a draft, and
carries at least one `.ipa` asset with a SHA-256 digest and a download URL.
Anything else is reported as withheld. When every candidate fails verification
the script exits non-zero instead of writing a feed that advertises nothing
installable. Feed synchronization is gated on the tag being the newest
publishable release, so rebuilding an older tag cannot rewrite what
subscribers see.

## Validation Contract

`Scripts/validate_ipa.py` is the gate every package must pass:

- exactly one `Payload/IyanZign.app` bundle and no unexpected archive roots;
- `CFBundleIdentifier` equals `com.iyanzign.app`;
- `CFBundleShortVersionString` equals the numeric core of `Config/VERSION`, `IyanZignReleaseVersion` carries the full semantic version, and `CFBundleVersion` is numeric;
- the executable is a Mach-O image for the requested platform, carries a code
  signature load command in every slice, and meets the minimum OS version;
- `embedded.mobileprovision` parses, matches the bundle identifier, has not
  expired, and is not a development profile;
- `codesign --verify --deep --strict` passes on the build host.

## Testing Strategy

- Unit tests cover every core module; new code carries at least eighty percent
  line coverage.
- `IyanZignTests/CoreTests/` exercises the signing engine (Mach-O slices, signature-slot
  embedding, strong and weak load-command injection, CodeDirectory determinism,
  archive round trips, profile parsing, CoreTrust export), the virtual runtime
  (identifier rewriting, side-by-side copies, cloning, isolated containers and
  defaults, removal),
  the loopback tunnel (settings, protocol configuration, checksums, packet
  parsing), the healer (stage transitions, mount short-circuit, failure
  mapping), and `.izbackup` sealing (round trip, wrong password, tampering).
- `IyanZignTests/AppTests/` covers the certificate health verdict (missing,
  healthy, expiring, expired profile, revoked, unchecked), the remaining-window
  fraction, and self-heal planning (healthy identity plans nothing, revocation
  and expiry plan a repair, a cached package is preferred over the catalog, a
  disabled coordinator plans nothing).
- Integration tests exercise the application layer against in-memory
  implementations of the platform protocols.
- Tests run on an iPhone simulator and on macOS in continuous integration and
  every night, never touching the network, the keychain, or real user data.

## Security Model

- Workflows declare minimum permissions; privileged workflows never execute
  pull request code.
- Signing material exists only as encrypted repository secrets, is imported
  into a temporary keychain, and is deleted when the job ends.
- Secrets are never logged or written into artifacts.
- The published portal has no upload endpoint. Identities, passwords, and
  profiles are read into page memory, verified locally, and discarded when the
  document closes.
- Installer bootstrappers download over HTTPS only, verify the SHA-256 digest
  before any installation step, and delete a mismatched download.
- Pairing records are created by the operating system under its own protection;
  the installers never copy, store, or transmit them.
- Vulnerability handling follows `SECURITY.md`.
