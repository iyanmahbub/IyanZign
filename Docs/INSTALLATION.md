# Installing IyanZign

IyanZign ships as signed packages for iPhone, iPad, and Mac from the
[Releases](https://github.com/iyanmahbub/IyanZign/releases) page, and the
[documentation portal](website/index.html) drives the same release data. This guide
covers system requirements, verification, over-the-air installation from
Safari, the command-line installers, USB and Wi-Fi pairing, and unattended
refresh for devices on cellular connections.

Every path in this guide verifies the package digest before anything reaches a
device. A package whose SHA-256 digest does not match the published value must
be discarded.

## System Requirements

| Platform | Minimum version | Architecture    | Package                |
| -------- | --------------- | --------------- | ---------------------- |
| iOS      | 17.0            | Apple silicon   | `.ipa`                 |
| iPadOS   | 17.0            | Apple silicon   | `.ipa`                 |
| macOS    | 15.0            | Apple silicon and Intel | `.zip`, `.dmg`     |

Each release lists its exact minimum OS version in the release notes, in the
[release feed](feeds/releases.json), and in the [update feed](feeds/appcast.xml).

Installation hosts must provide one of the following:

| Host              | Requirement                                                                 |
| ----------------- | --------------------------------------------------------------------------- |
| macOS             | Xcode 16 (`xcrun devicectl`) or `libimobiledevice` with `ideviceinstaller`  |
| Linux             | `libimobiledevice` and `ideviceinstaller` from the distribution repository  |
| Windows           | Apple Devices, Apple Mobile Device Support, and iLoader or `ideviceinstaller` |
| iPhone and iPad   | Safari on iOS or iPadOS 17 or later, for over-the-air installation           |

## Verifying a Download

1. Download the release `.ipa` and `SHA256SUMS` from the same release.
2. Compare the digests before installing anything:

   ```bash
   shasum -a 256 -c SHA256SUMS --ignore-missing
   ```

   Every listed file must report `OK`. On Linux use `sha256sum -c`; on Windows
   use `Get-FileHash .\IyanZign-<version>.ipa -Algorithm SHA256`.

The portal performs the same comparison automatically: it reads the SHA-256
digest published with the release asset, falls back to `SHA256SUMS`, and shows
the result above the download button.

## Safari Over-the-Air Deployment

iOS and iPadOS install a package from an over-the-air manifest: a property list
that names the package URL, the bundle identifier, the marketing version, and
the display title. Safari hands the manifest to `itms-services`, which installs
the package and asks the user to trust the signing identity.

```
itms-services://?action=download-manifest&url=https://host.example/manifest.plist
```

Deployment sequence:

1. **Sign the package.** Produce an `.ipa` signed for the devices that will
   install it. Distribution, ad hoc, and development signatures are supported;
   the target device must be covered by the provisioning profile.
2. **Host the artifacts.** Publish the `.ipa` and `manifest.plist` over HTTPS
   with a certificate the device trusts. Plain HTTP is rejected by iOS.
3. **Write the manifest.** The portal writes it for you, or use this shape:

   ```xml
   <?xml version="1.0" encoding="UTF-8"?>
   <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
   <plist version="1.0">
   <dict>
     <key>items</key>
     <array>
       <dict>
         <key>assets</key>
         <array>
           <dict>
             <key>kind</key><string>software-package</string>
             <key>url</key><string>https://host.example/IyanZign.ipa</string>
           </dict>
         </array>
         <key>metadata</key>
         <dict>
           <key>bundle-identifier</key><string>com.iyanzign.app</string>
           <key>bundle-version</key><string>1.0.0-beta.1</string>
           <key>kind</key><string>software</string>
           <key>title</key><string>IyanZign</string>
         </dict>
       </dict>
     </array>
   </dict>
   </plist>
   ```

4. **Open the link on the device.** Send the `itms-services` URL to Safari,
   confirm the install prompt, then trust the developer certificate under
   *Settings › General › VPN & Device Management*.

### Zero-Upload Browser Signer

The portal includes a signer that runs entirely in the browser. It accepts a
`.p12` identity, the identity password, a `.mobileprovision` profile, and the
`.ipa` package. The files are read with the File API into memory, decrypted with
Web Crypto, and never leave the device:

- The PKCS #12 container is parsed locally, including PBES2 with AES-CBC,
  PKCS #12 SHA-1 password-based encryption with RC2 or triple-DES, and the
  SHA-1 or SHA-256 message authentication code.
- The certificate subject, team identifier, validity window, and key type are
  shown so that the identity can be confirmed before use.
- The provisioning profile is decoded from its embedded property list: team
  identifier, expiration date, provisioned device count, and entitlements.
- The package is inspected as an archive: bundle identifier, version, build
  number, minimum OS version, and the embedded profile.
- The package digest is computed with SHA-256, and the manifest is generated
  without any network request.

Nothing is transmitted: the page has no upload endpoint, credentials are held in
page memory only, and closing the tab destroys them.

### Device Identification

A one-tap enrollment profile retrieves attributes that Safari does not expose to
web pages. The profile is a `Profile Service` payload that asks the enrolled
device to post its UDID, product model, OS version, serial number, IMEI, and
ICCID to an HTTPS endpoint you control:

1. Open the *Device inspector* section of the portal.
2. Enter the HTTPS endpoint that will receive the attributes.
3. Download `IyanZign-device-inspector.mobileconfig` and open it in Safari.
4. Install the profile under *Settings › Profile Downloaded*, then review the
   received report on your endpoint and remove the profile.

The panel beside the profile shows the values this browser can read directly:
product class, OS version, display mode, screen size, pixel ratio, language, and
network state.

## Command-Line Installation

Two bootstrappers perform the same sequence: resolve the repository, download
the latest versioned `.ipa`, verify its digest, prepare pairing credentials, and
install on the connected device.

### macOS and Linux

```bash
curl -fsSL https://iyanmahbub.github.io/IyanZign/website/install.sh | bash
```

The script resolves the repository from the page that served it. To inspect it
first, or to pass options, download it and run it locally:

```bash
curl -fsSL https://iyanmahbub.github.io/IyanZign/website/install.sh -o install.sh
bash install.sh --verify-only
bash install.sh --version v1.0.0-beta.1 --device <UDID> --yes
```

| Option             | Effect                                                   |
| ------------------ | -------------------------------------------------------- |
| `--version TAG`    | Install a specific release instead of the latest one     |
| `--repository`     | Override the detected `owner/repository` slug            |
| `--destination`    | Keep the verified package in a directory                 |
| `--device UDID`    | Target a specific connected device                       |
| `--verify-only`    | Download and verify without installing                   |
| `--dry-run`        | Print the resolved plan and exit                         |
| `--yes`            | Skip the confirmation prompt                             |

Environment equivalents: `IYANZIGN_REPOSITORY`, `IYANZIGN_VERSION`,
`IYANZIGN_DESTINATION`, `IYANZIGN_DEVICE`, `IYANZIGN_ASSUME_YES`.

### Windows

```powershell
irm https://iyanmahbub.github.io/IyanZign/website/install.ps1 | iex
```

For options, download the script and invoke it with parameters:

```powershell
irm https://iyanmahbub.github.io/IyanZign/website/install.ps1 -OutFile install.ps1
.\install.ps1 -VerifyOnly
.\install.ps1 -Version v1.0.0-beta.1 -Device <UDID> -Yes
```

| Parameter       | Effect                                                   |
| --------------- | -------------------------------------------------------- |
| `-Version`      | Install a specific release instead of the latest one     |
| `-Repository`   | Override the detected `owner/repository` slug            |
| `-Destination`  | Keep the verified package in a directory                 |
| `-Device`       | Target a specific connected device                       |
| `-VerifyOnly`   | Download and verify without installing                   |
| `-DryRun`       | Print the resolved plan and exit                         |
| `-Yes`          | Skip the confirmation prompt                             |

The Windows installer starts *Apple Mobile Device Service* when it is present
and disabled, enumerates connected devices, and installs through
`ideviceinstaller` or iLoader.

## USB and Wi-Fi Pairing

A device installs packages only over an authenticated link. The first
connection creates the trust record; later connections reuse it.

### USB pairing

1. Connect the device with a data-capable cable and unlock it.
2. Accept *Trust This Computer* and enter the device passcode.
3. Confirm the pairing record:

   ```bash
   idevicepair validate
   idevice_id -l
   ```

   An empty device list means the trust record was not created; unlock the
   device and repeat the step. On macOS with Xcode 16, `xcrun devicectl list
   devices` and `xcrun devicectl manage pair --device <UDID>` provide the same
   result.

### Wi-Fi pairing

1. Pair over USB once, then enable *Settings › General › VPN & Device
   Management › Developer Mode* on devices that require it.
2. Keep the device on the same network as the host and enable *Settings ›
   General › AirPlay & Continuity › Handoff* so the device advertises itself.
3. Use the wireless identifier reported by the pairing record:

   ```bash
   idevice_id --list --network
   ideviceinstaller --udid <WIRELESS-UDID> --install IyanZign-<version>.ipa
   ```

4. The pairing record is stored under `/var/lib/lockdown` on Linux and
   `/var/db/lockdown` on macOS. Removing it revokes the trust relationship.

## Cellular Auto-Refresh

Development and ad hoc signatures expire, and a device that is travelling may
have no computer nearby. Two mechanisms keep a device current over a cellular
connection.

### Shortcut-based refresh

1. Build a Shortcuts automation that opens the portal's installation link:
   `itms-services://?action=download-manifest&url=https://host.example/manifest.plist`.
2. Configure the automation to run on a schedule, and enable *Ask Before
   Running* off. iOS runs scheduled automations on cellular data when
   *Settings › Cellular › Wi-Fi Assist* is enabled and the shortcut declares no
   Wi-Fi requirement.
3. Add an *If* action that checks `Current Device › Battery Level` and skips the
   refresh below twenty percent.
4. Keep the manifest URL stable across releases: publish each build over the
   same path so the shortcut never needs to be edited.

### Endpoint-driven refresh

Serve the manifest from an endpoint that resolves the newest release, so the
device always installs what the release feed currently publishes. The portal
builds that document from live release data and keeps the digest visible, which
makes a mismatch detectable before the device installs anything.

## Updating

Open the portal, compare the release version with the installed build, and
install the newer package over the existing copy; user data is preserved. The
application also checks the [update feed](feeds/appcast.xml) and offers new versions
as they appear. Manual updates follow the same verification steps as a first
installation.

## Removing IyanZign

- **iPhone and iPad:** press and hold the application icon and choose *Remove
  App › Delete App*. Shared App Group data is removed with it.
- **macOS:** drag `IyanZign.app` from *Applications* to the Trash. To remove
  remaining preferences, delete
  `~/Library/Group Containers/group.com.iyanzign.app`.
- **Enrollment profile:** remove the device inspector profile under *Settings ›
  General › VPN & Device Management*.

## Troubleshooting

| Symptom                              | Resolution                                                                                   |
| ------------------------------------ | -------------------------------------------------------------------------------------------- |
| Checksum mismatch                    | Delete the file and download again; never install a mismatched package.                       |
| *Unable to Install* in Safari        | Confirm the manifest is served over HTTPS with a trusted certificate and that the profile covers the device. |
| *Untrusted Enterprise Developer*     | Trust the certificate under *Settings › General › VPN & Device Management*.                    |
| No device found by the installer     | Unlock the device, accept the trust prompt, and verify `idevice_id -l` lists it.              |
| Identity password rejected            | Confirm the `.p12` export password; the container MAC is verified before any key is read.     |
| Application fails to open on macOS   | Confirm the checksum, then allow the application under *System Settings › Privacy & Security*. |
| Update not offered                   | Check the release feed for the newest version and install it manually from the portal.        |

## Building from Source

Developers who prefer to build locally should follow the *Building from Source*
section of the repository `README.md`; the `Makefile` exposes every step
(`make setup`, `make build`, `make test`, `make archive`). The system design and
the release pipeline are documented in [ARCHITECTURE.md](ARCHITECTURE.md).
