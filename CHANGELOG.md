# Changelog

## 1.1.0 (2026-12-29)

- **Display Extension (experimental):** use your phone as an extra display for your Mac, over Wi-Fi. Click **Start** in the new **Display Extension** menu on the Mac, then tap the notification on your phone.
- Includes the fix from 1.0.1: the Android app no longer crashes with "LinkMyDroid keeps stopping" after about 6 hours in the background, on Android 15 and later

To update, install the new APK over the old one and replace the app on your Mac. You keep your pairing.

After the update, macOS asks for your login password so that LinkMyDroid can read its pairing key. Click **Always Allow**. If you click **Deny**, you have to pair your phone again.

See the [README](https://github.com/djuuan/LinkMyDroid#install) for how to install.

Known limitations of Display Extension:

- It is new and has had little testing, and only on macOS 27.3. It uses a private macOS API, because there is no public one, so a macOS update can break it.
- It needs the new version of both apps, a direct Wi-Fi connection, and **Screen & System Audio Recording** on the Mac. Quit LinkMyDroid and open it again after you allow that.
- No touch input or sound. If you fold or unfold the phone, start it again to use the full screen.

## 1.0.1 (2026-12-29)

- Fixed the Android app crashing with "LinkMyDroid keeps stopping" after about 6 hours in the background, on Android 15 and later

Install the new APK over 1.0.0 to keep your pairing. The Mac apps only have a new version number.

See the [README](https://github.com/djuuan/LinkMyDroid#install) for how to install.

## 1.0.0 (2026-12-28)

First public release.

- Shared clipboard, files, notifications with reply, SMS, photos and media controls between an Android phone and a Mac
- Phone screen on the Mac, through scrcpy or Android's own screen recording
- Mac lock from the phone and Bluetooth auto-lock
- LinkMyDroid Cast, a separate Mac app for screen mirroring
- Optional self-hosted relay

See the [README](https://github.com/djuuan/LinkMyDroid#install) for how to install.

Known limitations:

- The Mac apps need Apple silicon and are not notarized, so macOS blocks them until you click **Open Anyway**.
- Someone who records your encrypted traffic and can connect to your devices could resend an old message, such as a Mac lock or a request to send an SMS. They cannot read or change it. See [SECURITY.md](https://github.com/djuuan/LinkMyDroid/blob/main/SECURITY.md).
