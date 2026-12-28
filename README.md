# MacPorts UI

A native macOS app for [MacPorts](https://www.macports.org). It prefers prebuilt binaries, so most installs finish in seconds instead of compiling from source.

**Status:** 1.0.2.

This is an independent project. It is not part of, or endorsed by, the MacPorts Project.

The code was written with AI help. [Cloudflare's security audit skill](https://github.com/cloudflare/security-audit-skill) has been run on it twice. That is an automated review, not a review by a person.

## Screenshots

**Installed:** every port with its size, and whether anything still needs it.

![The Installed screen listing ports with version, variants, size and kind](docs/screenshots/installed.png)

**Browse:** search the ports tree and see whether a port is prebuilt before installing it.

![The Browse screen with search results and the details of one port](docs/screenshots/browse.png)

**Migrate:** move outdated Homebrew formulae to MacPorts.

![The Migrate screen comparing Homebrew and MacPorts versions](docs/screenshots/migrate.png)

**Activity:** queued and finished jobs with their output.

![The Activity screen with the job history and a log](docs/screenshots/activity.png)

## Features

- **Outdated:** see which ports have updates and upgrade them. Ports without a prebuilt archive can be compiled, after a confirmation.
- **Installed:** browse what you have, with disk usage, what each port is and what depends on it.
- **Browse:** search the whole ports tree and install with a variant picker.
- **Activity:** a queue of running and finished jobs with live output. Running jobs can be stopped, and the history is kept between launches. Hiding or unhiding a formula is logged there too.
- **Migrate:** move Homebrew formulae to MacPorts. Each port is installed and verified before the Homebrew copy is removed. Prebuilt archives are used unless you agree to compile. Formulae that Homebrew would refuse to remove are found before anything is installed, and ones that can't move can be hidden. The preview shows how much of your selection can move and what holds back the rest, and matches formulae that MacPorts calls something else.
- **Privileged helper (optional, macOS 14 or later):** a small background service so you aren't asked for your administrator password on every change.

## Requirements

- macOS 13 or later, on Apple Silicon or Intel
- [MacPorts](https://www.macports.org/install.php) installed

## Install

1. Download `MacPorts-UI-1.0.2.dmg` from the [latest release](https://github.com/joshmans/macports-ui/releases/latest).
2. Open the DMG and drag **MacPorts UI** onto the **Applications** shortcut.
3. Eject the DMG and launch MacPorts UI from Applications.

The app is signed with a Developer ID and notarized by Apple, so it opens without Gatekeeper warnings.

### Optional: enable the privileged helper

Without the helper, every install, upgrade or uninstall asks for your administrator password. To avoid that, open the helper settings (the shield button in the toolbar, or the app's Settings) and enable it. macOS will ask you to approve the background item in System Settings → General → Login Items.

The helper needs macOS 14 or later; on macOS 13 every change asks for the password. It only works for administrators; other accounts are asked for an administrator's password. It only runs `install`, `upgrade`, `uninstall` and `selfupdate`. Because MacPorts runs port build scripts as root, only install ports you trust.

## Build from source

You need the Swift toolchain (Xcode or the Command Line Tools). There is no Xcode project.

```bash
git clone https://github.com/joshmans/macports-ui.git
cd macports-ui
scripts/make-app.sh release
open "build/MacPorts UI.app"
```

This builds an ad-hoc signed app without the helper, so port changes use the password prompt. To build with the helper, sign with your own Developer ID certificate. Also change `APP_ID` in `scripts/make-app.sh` and the matching name in `Helper/com.otstechs.macportsui.helper.plist` to your own bundle identifier.

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/make-app.sh release
```

Add `NOTARY_PROFILE=<profile>` (from `xcrun notarytool store-credentials`) to notarize and staple too. To package a DMG afterwards:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE=<profile> scripts/make-dmg.sh
```

### Tests

```bash
swift test --package-path MacPortsKit
swift test --package-path MacPortsUI
```

## Known limitations

- Disk usage counts the files of active ports, not old versions or downloaded archives.
- Variants of dependencies can't be chosen, only those of the port you install.

## Layout

- `MacPortsKit/`: the library (running `port`, parsing, install planning, helper client) and the helper executable
- `MacPortsUI/`: the SwiftUI app
- `Helper/`: launch daemon plist
- `scripts/`: app, icon and DMG build scripts

## License

[MIT](LICENSE)
