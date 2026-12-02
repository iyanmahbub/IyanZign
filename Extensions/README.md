# IyanZign — app extensions

| Directory | Target | Purpose |
| --- | --- | --- |
| `IyanZignWidget/` | `IyanZignWidget` | WidgetKit extension showing the installed application count and the tunnel state, read from the App Group through `IyanZignShared`. |
| `IyanZignIntents/` | `IyanZignIntents` | App Intents so Shortcuts can sign a package or enable just-in-time compilation without opening the app. |
| `IyanZignTunnel/` | `IyanZignTunnel` | Packet tunnel provider. The principal class subclasses the engine's tunnel and is started by `NETunnelProviderManager`. |
| `IyanZignShare/` | `IyanZignShare` | Share sheet extension that copies a shared package into the App Group inbox. |

Each extension links `IyanZignShared` and, where it needs the engine, links
`IyanZignCore`. Every target is built with `APPLICATION_EXTENSION_API_ONLY`, so
it may only call API that Apple marks as extension-safe, and each one carries its
own entitlements under `Resources/Entitlements/`.
