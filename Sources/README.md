# IyanZign — application layer

This directory holds the SwiftUI application: the entry point, the navigation
routes, the observable state object, and the screens that sit on top of
`IyanZignCore`.

| File | Responsibility |
| --- | --- |
| `App/IyanZignApp.swift` | `@main` scene, window sizing, deep-link handoff. |
| `App/IZAppModel.swift` | Observable state shared by every screen, plus the adapters that connect the tunnel, the healer, and the runtime to the core protocols. |
| `App/IZAppPaths.swift` | Application Group container, runtime root, and backup directory resolution. |
| `App/IZDeepLink.swift` | `iyanzign://` routes and `.izbackup` document detection. |
| `App/IZRootView.swift` | Tab shell that renders the current route. |
| `App/IZLibraryView.swift` | Installed applications, package import, and container export. |
| `App/IZSettingsView.swift` | Signing identity import, tunnel control, JIT healing, and troubleshooting. |

The layer is deliberately thin: it never parses a binary format, never signs a
Mach-O image, and never speaks to a device directly. Everything of that kind
lives in `Core/` and is reached through the public API of `IyanZignCore`.
