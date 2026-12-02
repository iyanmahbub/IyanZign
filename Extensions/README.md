# IyanZign — app extensions

| Directory | Target | Purpose |
| --- | --- | --- |
| `Widget/` | `IyanZignWidget` | A small WidgetKit extension showing the number of installed applications and whether the tunnel is running. Values are read from the Application Group and shared through `IyanZignCore`'s runtime types. |
| `Intents/` | `IyanZignIntents` | App Intents so Shortcuts can sign a package or enable just-in-time compilation without opening the app. |

Both extensions link `IyanZignCore` and are embedded into the application bundle
by `project.yml`. They are built with `APPLICATION_EXTENSION_API_ONLY`, so they
may only call API that Apple marks as extension-safe.
