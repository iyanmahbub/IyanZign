# Application resources

`Assets.xcassets` carries the accent colour the interface uses; the icon artwork
is added here once it is final, as its own icon set. The target ships no other
resource: the property lists and the entitlements are supplied by the build
(XcodeGen writes the property lists from `project.yml`, and every entitlement
lives in `Resources/Entitlements/`).
