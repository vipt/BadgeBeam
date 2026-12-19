# BadgeBeam

[日本語](README.ja.md) · macOS 14+ · Apple silicon · [MIT](LICENSE)

BadgeBeam watches the Dock badges you choose and lights up the edges of every display when a badge appears or increases. Choose a color, animation, tone and repeat interval for each app. The settings window can stay closed while the bell in the menu bar keeps watch.

**[Download BadgeBeam 0.4.1 for Mac (DMG)](https://github.com/vipt/BadgeBeam/releases/download/v0.4.1/BadgeBeam-0.4.1-arm64.dmg)** · [Latest release and SHA-256](https://github.com/vipt/BadgeBeam/releases/latest)

![BadgeBeam settings showing Mail and Messages with glow and sound alerts enabled for Mail](docs/settings-en.png)

*Example settings with simulated badge values. The app supports Japanese and English.*

## Install the DMG

The release build requires an Apple silicon Mac running macOS 14 or later. Quit any running copy of BadgeBeam before updating.

1. Open `BadgeBeam-<version>-arm64.dmg` and drag BadgeBeam to **Applications**.
2. Eject the disk image and open BadgeBeam from **Applications**.
3. Allow Accessibility access as described under **Set up**. Look for the bell in the menu bar.

## Build from source

The release was built with Xcode 26.4 and Swift 6.3. Select that toolchain to build from source. The app has no third-party dependencies. Run these commands at the repository root.

```sh
swift test
Scripts/build.sh
open build/BadgeBeam.app
```

The default build uses ad hoc signing. If you have a local Apple Development identity, you can keep a consistent signing identity and install directly into your user Applications folder. Quit BadgeBeam before updating. Use one installation path for subsequent builds.

```sh
SIGN_IDENTITY="Apple Development" OUTPUT_DIR="$HOME/Applications" Scripts/build.sh
open "$HOME/Applications/BadgeBeam.app"
```

Build the app bundle with the script to include its menu bar configuration, icon and privacy text. The script only replaces a bundle with BadgeBeam’s identifier. A development build is for local use.

## Set up

1. After the first setup window has been closed, choose **Settings…** in the BadgeBeam menu to open it again. Open **Privacy & Security → Accessibility** in System Settings. Enable BadgeBeam. If it is missing, use **Show in Finder** and drag the app into the list. Changing the signing identity can require removing and adding this entry again.
2. Use **Add from Dock** to select one or more apps. The first reading becomes the baseline. Pick an interval between 0.1 and 5 seconds. The default is 1 second for all apps. Updates keep the saved interval.
3. New badges, increases and changed text trigger alerts. A lower count produces no new alert. Clearing the badge ends only that app’s alert.
4. Enable glow, repeating sound, both or neither. With both off, the menu bar still shows the alert. **Test alert** previews the effects for four seconds. Reduce Motion uses steady edges.
5. Set **Alert volume** under **All apps** from 0% to 100%. The default is 50%. This applies to alerts and previews. At 0%, glow and menu bar alerts still work. System volume stays unchanged.
6. Use the bell to acknowledge one app or all apps, review recent changes, pause or reopen settings. Pausing stops new reads. Acknowledge outstanding alerts separately.

### Open at Login

Open at Login defaults to on. At first launch, including after an upgrade from 0.3 or earlier, BadgeBeam makes one registration attempt if it is unregistered. You can turn it off under **All apps** in Settings, in the initial setup window or from the bell menu. BadgeBeam respects subsequent changes in macOS and does not automatically register again.

If approval is pending, choose **Allow…** to open System Settings and approve BadgeBeam. Once setup is complete, BadgeBeam starts in the menu bar at login.

## Privacy and limits

The app uses Accessibility to query the Dock process. This macOS permission is broad. BadgeBeam reads the Dock list, icon paths and selected badge labels. It does not record the screen, read message bodies or send data to a server. It runs outside App Sandbox. You can revoke access in System Settings.

App references, per-app effects, shared alert volume, the polling interval, a flag recording login setup, onboarding state and window position go into local preferences. Recent changes are limited to 12 in memory. Badge changes between polls, badges drawn as part of an icon, and repeated deliveries with an unchanged label may go undetected. A missing or unreadable icon never counts as a cleared badge.

## Development

The isolated Dock reader retains only selected accessibility elements. It checks identity on each read and periodically rediscovers the Dock list. A single cancellable loop waits after each read. While settings are open, a second process runs the same executable to display the AppKit controls. Closing the window releases its image and font caches. Total memory is temporarily higher while both processes are running. Two anonymous pipes carry display state and edits. The menu bar process owns all Dock access, comparisons, recent history and ongoing alerts. Closing the window keeps those running. Core Animation draws four slim, click-through strips per display while an alert is active.

Run `swift test` before submitting changes. Tests use synthetic input and do not ask for Accessibility permission. For manual checks, try two apps with different tones, clear one badge, reorder Dock icons, then pause and resume. Please omit personal badge values, paths and signing identities from issue reports.

### Preparing a release

On Apple silicon, install `dmgbuild==1.6.5` in an active Python virtual environment. Use a Developer ID Application signing identity and a Keychain profile for `notarytool` named `BadgeBeam`. Override these with `DEVELOPER_ID` and `NOTARY_PROFILE` if needed. Update both version fields in `Resources/Info.plist` for each new release.

```sh
Scripts/release.sh package
Scripts/release.sh submit
Scripts/release.sh finish
```

The submit step sends the signed DMG to Apple. If review is still in progress, rerun only `finish` later. After approval, it staples the ticket and verifies the image and app. The DMG and SHA-256 file in `build/release/` are ready to attach to GitHub Releases. Publishing is a separate step.
