# IyanZignShared — cross-process state

A small framework that the application, the widget, the intents runner, the
tunnel extension, and the share sheet all link. It owns the App Group identifier
and the record shapes, so no target re-declares a suite name or a defaults key.

| File | Contents |
| --- | --- |
| `AppGroupStore.swift` | `IZAppGroup` (identifier, container, defaults, directories) and `IZAppGroupStore` (snapshot, inbox, deposit, clear). |
| `SharedModels.swift` | `IZSharedSnapshot` and `IZSharedInboxItem`, both `Codable` and `Sendable`. |

Rules:

- The application is the only writer of the snapshot; every other surface reads.
- The share sheet deposits files; the application drains them.
- The store keeps no state of its own, so any isolation domain may call it.
- Scalar mirrors of the snapshot stay readable so an older widget build keeps
  showing a count instead of zero.
