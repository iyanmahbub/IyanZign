# Installing IyanZign

IyanZign ships as signed packages for iPhone, iPad, and Mac from the
[Releases](https://github.com/iyanmahbub/IyanZign/releases) page. This guide
covers system requirements, download, verification, installation, updating,
and removal.

## System Requirements

| Platform | Minimum version | Architecture    | Package                |
| -------- | --------------- | --------------- | ---------------------- |
| iOS      | 17.0            | Apple silicon   | `.ipa`                 |
| iPadOS   | 17.0            | Apple silicon   | `.ipa`                 |
| macOS    | 14.0            | Apple silicon   | `.pkg`, `.zip`, `.dmg` |

Each release lists its exact minimum OS version in the release notes and in
the [release feed](releases.json).

## Download and Verify

1. Open the latest release on the [Releases](https://github.com/iyanmahbub/IyanZign/releases) page.
2. Download the package for your platform **and** the `SHA256SUMS` file from
   the same release.
3. Verify the download before installing anything:

   ```bash
   shasum -a 256 -c SHA256SUMS --ignore-missing
   ```

   Every listed file must report `OK`. If a file reports `FAILED`, delete it
   and download again.

## Installing on iPhone and iPad

iOS and iPadOS install packages (`.ipa`) must be signed for your device or
installed through a distribution channel. Choose the path that matches how you
obtained the build:

- **Signed for your Apple ID:** open Xcode, connect the device, open
  *Window › Devices and Simulators*, select the device, and drop the `.ipa`
  onto *Installed Apps*.
- **Development-signed build from source:** follow the build steps in the
  repository `README.md`, then run the application on the device from Xcode.

After installation, trust the developer certificate under
*Settings › General › VPN & Device Management* if the system prompts you.

## Installing on macOS

1. Verify the package checksum as described above.
2. Double-click the `.pkg` installer and follow the prompts, or open the
   `.zip`/`.dmg` and drag `IyanZign.app` into *Applications*.
3. Launch IyanZign from *Applications*. Developer ID signed and notarized
   builds open directly; Gatekeeper verifies the signature on first launch.

If macOS reports that the application "cannot be opened" or is "damaged", the
download failed verification. Delete the package, confirm its checksum, and
download it again.

## First Launch

- Grant the permissions the application requests; every permission is
  explained in context before it is needed.
- IyanZign registers the `iyanzign://` URL scheme so other applications can
  open it directly through deep links.
- Application data is stored in the shared App Group container
  (`group.com.iyanzign.app`), so widgets and extensions see the same state.

## Updating

The application checks the [update feed](appcast.xml) published on the
[documentation site](https://iyanmahbub.github.io/IyanZign/) and offers new
versions as they appear. To update manually, download the newer package from
the Releases page, verify its checksum, and install it over the existing copy;
user data is preserved.

## Removing IyanZign

- **iPhone and iPad:** press and hold the application icon and choose
  *Remove App › Delete App*. Shared App Group data is removed with it.
- **macOS:** drag `IyanZign.app` from *Applications* to the Trash. To remove
  remaining preferences, delete `~/Library/Group Containers/group.com.iyanzign.app`.

## Troubleshooting

| Symptom                              | Resolution                                                                                   |
| ------------------------------------ | -------------------------------------------------------------------------------------------- |
| Checksum mismatch                    | Delete the file and download again from the Releases page; never install a mismatched file.  |
| Application fails to open on macOS   | Confirm the checksum, then open *System Settings › Privacy & Security* and allow the application if prompted. |
| Installation fails on iPhone or iPad | Confirm the package was signed for your device or Apple ID, then reinstall from Xcode.      |
| Update not offered                   | Check the release feed for the latest version and update manually from the Releases page.    |

## Building from Source

Developers who prefer to build locally should follow the *Building from
Source* section of the repository `README.md`; the `Makefile` exposes every
step (`make setup`, `make build`, `make test`, `make archive`).
