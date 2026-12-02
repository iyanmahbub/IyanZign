# IyanZign — application target

The application target follows the reference layout: one folder per role, and no
folder that exists only to hold another folder.

| Path | Responsibility |
| --- | --- |
| `App/` | Scene entry point, `iyanzign://` routing, root shell. |
| `Features/` | Screens: the library and the device, backup, and settings surfaces. |
| `Models/` | The observable state object shared by every screen. |
| `Services/` | Engine adapters: developer image mounting, debug attachment, shared-state publishing, and container resolution. |
| `Resources/` | Asset catalog and the files the target ships beyond code. |

The layer is deliberately thin: it never parses a binary format, never signs a
Mach-O image, and never speaks to a device directly. Everything of that kind
lives in `IyanZignCore/` and is reached through the framework's public API;
cross-process state lives in `IyanZignShared/`.
