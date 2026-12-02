# Application resources

`Assets.xcassets` carries the accent colour and the app icon slots for every
platform destination. The target ships no other resource: the icon artwork, the
property lists, and the entitlements are supplied by the build (XcodeGen writes
the property lists from `project.yml`, and every entitlement lives in
`Resources/Entitlements/`).
