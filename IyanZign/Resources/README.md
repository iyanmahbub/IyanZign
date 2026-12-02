# Application resources

`Assets.xcassets` carries the accent colour and the `AppIcon` set: a 1024-point
image for iOS and a 512-point image at 2x for macOS, both opaque so the system
never composites them over white. The target ships no other resource — the
property lists and the entitlements are supplied by the build (XcodeGen writes
the property lists from `project.yml`, and every entitlement lives in
`Resources/Entitlements/`).
