# Security

## Report a vulnerability

Use [Report a vulnerability](https://github.com/djuuan/LinkMyDroid/security/advisories/new) on GitHub. Please do not open a public issue. Only the latest release gets fixes.

## How the link is protected

- The Mac creates a random 256-bit key for each phone and shows it in the pairing QR code. It is never sent over the network.
- The Mac accepts only the phone you selected. It closes a connection that cannot show it has that phone's key, including one from your other paired phones, without interrupting the link.
- All data between the devices is encrypted and authenticated with ChaCha20-Poly1305, with a separate key for each direction. See the [protocol specification](protocol/SPEC.md).
- The relay is optional and forwards encrypted data. It cannot read the contents. It does see the IP addresses, a room ID, and the timing and size of the traffic.
- The keys are stored in the Keychain on the Mac and in encrypted preferences on Android. If that storage is unavailable, both apps fall back to a private file that is not encrypted by the app.

## Known limitations

- **Replay.** Only a repeat within the current sending session is rejected. Someone who records your encrypted traffic and can connect to your devices, or who runs the relay you use, could resend a message from an older session, such as a Mac lock or a request to send an SMS. This can also interrupt the link. They cannot read or change it.
- **No forward secrecy.** All sessions use keys derived from the pairing key. Someone who gets that key can decrypt traffic they recorded earlier.
- **The phone and the Mac trust each other.** Anyone with control of one paired device can use the features enabled on the other.
- **Wireless debugging.** Background clipboard capture and scrcpy need Android's debugging features, which give a trusted computer broad access to the phone. Leave them off if you do not use them.

No independent security audit has been done.
