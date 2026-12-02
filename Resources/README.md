# Shared resources

`Entitlements/` holds one property list per signed target. The identifiers match
the target names exactly, and each file declares only what its target needs:

| File | Declares |
| --- | --- |
| `IyanZign.entitlements` | App Group, Keychain access group, and the packet tunnel provider point the application starts. |
| `IyanZignWidget.entitlements` | App Group membership. |
| `IyanZignIntents.entitlements` | App Group membership. |
| `IyanZignTunnel.entitlements` | App Group membership plus the packet tunnel provider point. |
| `IyanZignShare.entitlements` | App Group membership. |

The property lists that XcodeGen writes from `project.yml` are generated into
`Resources/` at generation time and are not tracked.
