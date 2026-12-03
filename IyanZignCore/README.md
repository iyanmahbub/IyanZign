# IyanZignCore — core engine

`IyanZignCore` is the framework every other target links against. `CoreModule.swift`
exposes its identity and `CoreBridge.h` carries the inline C surface. It has no
interface of its own: no views, no view models, and no user-facing strings
beyond diagnostics.

| Module | Contents |
| --- | --- |
| `MachO/` | Mach-O parsing, the bounds-checked binary reader, and bundle facts. |
| `Support/` | Failure type and codes, diagnostics, a bounds-checked big-endian reader/writer, DER encoding, digests, HTTP, TCP sockets, and Keychain helpers. |
| `DeviceLink/` | Pairing records, the mux client, the lockdown client, the file service, the installation proxy, the anisette client, the developer portal client, and the App ID quota ledger. |
| `CodeSign/` | Mach-O parsing and rewriting, CodeDirectory construction, X.509 handling, PKCS#12 identity import, CMS detached signatures, provisioning-profile parsing, OCSP, ZIP archives, bundle facts, library injection, and the signing engine that ties them together. |
| `SandboxRuntime/` | Virtual installations: bundle identity rewriting, per-application containers, defaults isolation, Keychain isolation, and dynamic payload loading. |
| `DeviceLink/Tunnel/` | The loopback packet tunnel: configuration, network settings, the TCP relay, checksums, and the Network Extension provider. |
| `SandboxRuntime/JIT/` | Developer disk image and cryptex mounting, the debug server session, and the healer that drives both. |
| `Backup/` | Encrypted `.izbackup` export and import for certificates, credentials, feeds, and containers. |

Rules that apply to every file in this directory:

- No stubs. If a step cannot be completed, the code throws a typed `IZError`
  that names the boundary that failed; it never returns a placeholder value.
- Every public type is prefixed with `IZ`, every identifier is reverse-DNS under
  `com.iyanzign`, and nothing depends on private Apple frameworks.
- Types are `Sendable` or actors. Shared mutable state is isolated, and blocking
  work never runs on the main actor.
- File and network access goes through the support layer so error messages,
  bounds checks, and timeouts behave identically everywhere.
