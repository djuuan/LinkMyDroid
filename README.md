<p align="center"><img src="assets/icons/linkmydroid-mac-master.png" width="128" alt="LinkMyDroid icon"></p>

# LinkMyDroid

Your Android phone and your Mac, working as one. Clipboard, files, notifications, SMS, photos, media controls and your phone's screen, over an encrypted link on your own Wi-Fi. No account, no cloud, no analytics.

## Features

| Feature | Details |
|---|---|
| **Shared clipboard** | Text and images in both directions, with history. Background capture on Android is optional and uses Wireless debugging. |
| **Files and folders** | Resumable transfers up to 1 GB per file, checked with SHA-256. Drag and drop, or Finder ▸ Share ▸ Send to Phone. |
| **Notifications** | Android notifications as macOS banners, with inline reply and two-way dismiss. |
| **SMS** | Read conversations and reply from your Mac. |
| **Photos** | Browse your phone's 200 newest photos. Full resolution is transferred only when you ask for it. |
| **Phone screen** | Mirror and control your phone with the bundled [scrcpy](https://github.com/Genymobile/scrcpy) (USB or Wireless debugging), or with Android's own screen recording. |
| **Display Extension** | Use your phone as an extra display for your Mac, over Wi-Fi. Experimental. |
| **Media controls** | Now Playing with artwork, play, pause, skip, seek and volume. |
| **Lock your Mac** | Lock from your phone, or automatically over Bluetooth when you walk away. |
| **Battery** | Battery level and charging state of both devices. |

`LinkMyDroid Cast` is a separate Mac app with only the scrcpy screen mirroring.

## Requirements

- A Mac with Apple silicon and macOS 14 or later
- A phone with Android 11 or later
- Both on the same network, or your own [relay server](server/README.md)

## Install

Download the files from the [latest release](https://github.com/djuuan/LinkMyDroid/releases/latest).

### Mac

1. Open `LinkMyDroid.dmg` and drag LinkMyDroid to Applications.
2. Open the app. macOS blocks it the first time, because it is not notarized by Apple.
3. Go to **System Settings ▸ Privacy & Security** and click **Open Anyway**.
4. Allow Local Network access when macOS asks. Without it, the phone cannot connect.

### Android

1. Open `LinkMyDroid.apk` on your phone and allow your browser or file manager to install apps.
2. Android may block Notification access and Accessibility for apps installed this way. If it does, open **Settings ▸ Apps ▸ LinkMyDroid ▸ ⋮ ▸ Allow restricted settings**.

In some countries, Android also asks for extra steps before it installs an app from a developer who is not verified with Google. See [Android developer verification](https://developer.android.com/developer-verification).

#### If Play Protect blocks the app

In some countries, Google Play Protect stops the installation with "App blocked to protect your device". It does this for any app from a browser, messaging app or file manager that can read SMS, read notifications or use Accessibility. LinkMyDroid can do all three, for the features under [Permissions](#permissions). See [Google's explanation](https://developers.google.com/android/play-protect/warning-dev-guidance).

You can install it over USB from your Mac instead. Keep Play Protect on.

1. Install the Mac app first. It contains `adb`, the tool used below.
2. Download `LinkMyDroid.apk` to the Downloads folder on your Mac.
3. On the phone, open **Settings ▸ About phone ▸ Software information** (on some phones, only **About phone**) and tap **Build number** seven times. Then turn on **USB debugging** in **Developer options**.
4. Connect the phone with a cable and run this in Terminal:

   ```sh
   /Applications/LinkMyDroid.app/Contents/Resources/scrcpy/adb install -r ~/Downloads/LinkMyDroid.apk
   ```

5. If it says `unauthorized`, tap **Allow** on the phone and run the command again.
6. Turn **USB debugging** off again, unless you use scrcpy screen mirroring over USB.

### Pair

1. On the Mac, click **Pair Phone**.
2. On the phone, tap **Scan QR code** and point the camera at the Mac.

The QR code contains the encryption key. Do not share a picture of it. To revoke it, or to pair the same phone again, use **Settings ▸ Connection ▸ Reset Key** on the Mac.

#### Several phones

Click **+** (**Add Phone**) next to the phone's name on the Mac to pair another one. Each phone gets its own key and stays paired until you remove it in **Settings ▸ Connection**.

The Mac links to one phone at a time. To switch, click the phone's name in the sidebar or the menu bar panel. This stops transfers and casts in progress and clears the last phone's notifications, messages and photos from the Mac. **Add Phone** does the same, even if you close it without pairing.

If you use scrcpy over USB, choose the phone under **Screen Cast ▸ Target Device** after you switch.

## Permissions

Each Android permission belongs to one feature. You can refuse any of them and use the rest.

| Permission | Used for |
|---|---|
| Notification access | Mirroring notifications, media controls |
| SMS, Contacts | Messages, with contact names |
| Photos | Photo browser |
| Camera | Scanning the pairing QR code |
| Nearby devices | Bluetooth auto-lock |
| Accessibility | Clicks and swipes from the Mac while you share your screen without ADB |

On the Mac, Display Extension needs **Screen & System Audio Recording**. The app uses it only to send that one display to your phone.

Android also lets the app see which apps are installed, without asking. It uses this to show the names of the apps that send notifications.

See [PRIVACY.md](PRIVACY.md) for what is stored and where, and [SECURITY.md](SECURITY.md) for the security model and its known limitations.

## Build from source

You need a Mac with Xcode, [Bun](https://bun.sh) (for the relay tests) and these tools in `tools/`, which is not part of the repository:

| Path | Contents | Version used |
|---|---|---|
| `tools/jdk-17/` | [Temurin JDK 17](https://adoptium.net/temurin/releases/?version=17) for macOS, so that `tools/jdk-17/Contents/Home/bin/java` exists | 17.0.21 |
| `tools/android-sdk/` | [Android SDK](https://developer.android.com/tools/sdkmanager) with `platforms;android-35`, `build-tools;35.0.0`, `build-tools;36.0.0` and accepted licenses | |
| `tools/xcodegen/` | [XcodeGen](https://github.com/yonaskolb/XcodeGen/releases) release, so that `tools/xcodegen/bin/xcodegen` exists | 2.49.1 |
| `tools/scrcpy/` | [scrcpy](https://github.com/Genymobile/scrcpy/releases) release for macOS aarch64, so that `tools/scrcpy/scrcpy` exists | 5.2 |

Set `TOOLS=/path/to/tools` if you keep them elsewhere.

```sh
./build.sh setup-keys   # once: creates your own Android keystore and Mac signing certificate
./build.sh mac          # out/LinkMyDroid.dmg
./build.sh cast         # out/LinkMyDroid-Cast.dmg
./build.sh android      # out/LinkMyDroid.apk
./build.sh test         # Swift, Kotlin and relay tests
```

`setup-keys` adds a self-signed certificate to your login keychain and trusts it for code signing. An APK signed with your own key cannot update one from the releases page. Uninstall that one first.

## Project layout

- [`mac/`](mac): Swift 6 and SwiftUI app, Finder share extension and LinkMyDroid Cast
- [`android/`](android): Kotlin and Jetpack Compose app
- [`server/`](server): optional relay for when the devices are on different networks (Bun)
- [`protocol/`](protocol): the `LMD1` wire protocol and the test vectors both apps are checked against

## License

[MIT](LICENSE). The apps contain third-party software under its own licenses: see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

LinkMyDroid is not affiliated with Apple or Google. Android is a trademark of Google LLC. Mac and macOS are trademarks of Apple Inc.
