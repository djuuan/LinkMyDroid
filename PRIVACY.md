# Privacy

LinkMyDroid has no account, analytics, advertising or crash reporting, and its developer runs no server for it. Your data goes directly between your phone and your Mac, or through a relay that you set up yourself.

## What is transferred

Only what the features you use need: clipboard contents, files, notifications, SMS messages with contact names, photos, the current media, battery level, device names and local network addresses, your phone's screen while you share it, and the extra Mac display while your phone shows it. All of it is encrypted between the two devices. See [SECURITY.md](SECURITY.md).

## What is stored

- **Mac:** the name and pairing key of each paired phone in your Keychain, settings in the app's preferences, and received files in `Downloads/LinkMyDroid` or the folder you choose.
- **Phone:** the pairing key and settings in the app's private storage, a debugging key if you use background clipboard capture, and received files in `Downloads/LinkMyDroid`.
- **Relay:** nothing on disk. It keeps connected devices in memory and counts forwarded messages and bytes.

The pairing key and settings on the phone are excluded from Android backups.

## Remove your data

Remove the pairing in the phone app, then uninstall both apps. On the Mac, also delete the `com.kenny.linkmydroid.mac` entry in Keychain Access. Received files stay until you delete them.
