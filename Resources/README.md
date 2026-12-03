# Application resources

`Assets.xcassets` carries the accent colour and the complete `AppIcon` family:
Light, Dark (OLED black), Tinted, and Clear appearances for iOS, plus the full
macOS scale ladder. Every opaque variant is rendered without an alpha channel
so the system never composites the artwork over white. `default-sources.json`
ships the audited 84-endpoint catalog index. The target ships no other resource — the
property lists and the entitlements are supplied by the build (XcodeGen writes
the property lists from `project.yml`, and every entitlement lives in
`Resources/Entitlements/`).
