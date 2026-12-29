# LinkMyDroid Wire Protocol Specification (`LMD1`)

Encrypted binary protocol connecting a macOS host and an Android device over direct LAN TCP or an optional zero-knowledge WebSocket relay.

## 1. Pairing & Identity

Pairing is initiated on the Mac, which generates a new record for each phone:
- `pairId`: 16-byte random identifier, hex-encoded (32 lowercase hex chars).
- `masterKey`: 32-byte cryptographically random secret, base64url-encoded (no padding).
- `macId`: UUIDv4 string identifying the Mac.
- `macName`: Human-readable Mac name.
- `lanHost`: Mac local IPv4 address (optional hint; Bonjour `_linkmydroid._tcp` is primary).
- `lanPort`: TCP port (default `47821`).
- `bleUuid`: 128-bit UUID advertised by the paired Android phone for proximity auto-lock (default base namespace `8D3A0001-5B9C-4E1A-9F72-6C4E12A80001` or per-pair random UUID).
- `relayUrl`: Optional `wss://` or `ws://` relay endpoint.
- `relayToken`: Optional bearer token for the self-hosted relay.

A Mac can keep records of several phones, but uses one at a time: it advertises that `pairId`, joins that relay room, and accepts only that key.

### QR Payload URI Format

```
linkmydroid://pair?v=1&pid=<pairId>&k=<masterKeyB64Url>&mid=<macId>&name=<urlEncodedName>&host=<lanHost>&port=<lanPort>&ble=<bleUuid>[&relay=<urlEncodedRelayUrl>&rtok=<urlEncodedToken>]
```

## 2. Key Derivation & AEAD Encryption

From the 32-byte `masterKey` and UTF-8 `pairId`, derive two directional 32-byte symmetric keys using **HKDF-SHA256** (RFC 5869):
- `salt = UTF8("LMD1:" + pairId)`
- `keyMacToPhone = HKDF-SHA256(ikm = masterKey, salt = salt, info = UTF8("mac->phone"), len = 32)`
- `keyPhoneToMac = HKDF-SHA256(ikm = masterKey, salt = salt, info = UTF8("phone->mac"), len = 32)`
- `relayRoomId = HEX(HMAC-SHA256(key = masterKey, data = UTF8("LMD1:relay-room:" + pairId)))` (64 lowercase hex chars — opaque to the relay)

### Nonces & Replay Protection

There is no handshake. Every frame carries what the receiver needs to decrypt it:
- Nonce (12 bytes):
  - Bytes `0..3`: big-endian `epoch`, a random 32-bit value the sender picks when it starts its link
  - Bytes `4..11`: big-endian `seq`, starting at `1` and incremented for every frame sent in that epoch
- Associated data (AAD, 18 bytes):
  - Bytes `0..3`: Magic ASCII `"LMD1"` (`0x4C, 0x4D, 0x44, 0x31`)
  - Byte `4`: Direction (`0x01` = Mac→Phone, `0x02` = Phone→Mac)
  - Byte `5`: Frame Type (`uint8`)
  - Bytes `6..9`: `epoch` (`uint32` big-endian)
  - Bytes `10..17`: `seq` (`uint64` big-endian)
- Cipher: **ChaCha20-Poly1305** (IETF RFC 8439, 12-byte nonce, 16-byte tag appended to ciphertext).

On a new LAN connection the phone sends the first frame, a `PING`. The Mac sends nothing before that frame decrypts with the active key. It then drops the previous connection and answers with its own `PING`. It closes the connection if the frame does not decrypt, or if none arrives within 5 seconds. The phone treats the link as up once it has decrypted a frame from the Mac, and otherwise tries again.

A receiver drops a frame whose `seq` is not higher than the last one in the current epoch. It accepts any new epoch, and forgets the last one on a new LAN connection, so frames recorded earlier can be replayed under their old epoch. See `SECURITY.md`.

## 3. Binary Wire Framing

Every packet on TCP (and every binary WebSocket message over the relay) uses this exact framing:

| Offset | Size | Field | Description |
|---|---|---|---|
| 0 | 4 | `totalLen` | Big-endian `uint32`: byte length of everything following `totalLen` (`18 + ciphertext.len + 16`) |
| 4 | 4 | `magic` | ASCII `"LMD1"` (`0x4C4D4431`) |
| 8 | 1 | `direction` | `0x01` (Mac→Phone) or `0x02` (Phone→Mac) |
| 9 | 1 | `frameType` | Message type ID (`uint8`) |
| 10 | 4 | `epoch` | Big-endian `uint32` per-connection random epoch |
| 14 | 8 | `seq` | Big-endian `uint64` strictly monotonic sequence number (`>= 1`) |
| 22 | N | `ciphertext` | ChaCha20-Poly1305 encrypted plaintext |
| 22+N | 16 | `tag` | Poly1305 authentication tag |

Maximum frame size (`totalLen`): `2 * 1024 * 1024` (2 MiB). File transfers chunk payloads into `256 KiB` binary chunks.

## 4. Frame Types & Payloads

All JSON payloads are UTF-8 encoded JSON objects. Binary bulk frames use a compact binary header followed by raw bytes.

| Type ID | Name | Direction | Payload Format |
|---|---|---|---|
| `0x01` | `PING` | Both | JSON `{ "ts": <unixMs> }` |
| `0x02` | `PONG` | Both | JSON `{ "ts": <unixMs> }` |
| `0x03` | `DEVICE_STATUS` | Both | JSON `{ "deviceName": string, "batteryLevel": int (0..100), "isCharging": bool, "adbPort": int?, "ipAddress": string? }` |
| `0x10` | `CLIPBOARD_TEXT` | Both | JSON `{ "id": string, "text": string, "sha256": string, "ts": int64 }` |
| `0x11` | `CLIPBOARD_IMAGE` | Both | Binary: `[4B jsonLen][json: {id,mime,sha256,ts}][raw image bytes]` |
| `0x20` | `FILE_OFFER` | Both | JSON `{ "transferId": string, "relativePath": string, "fileName": string, "totalBytes": int64, "chunkSize": int, "sha256": string, "batchId": string?, "batchTotal": int? }` |
| `0x21` | `FILE_RESUME` | Both | JSON `{ "transferId": string, "offset": int64, "accepted": bool, "reason": string? }` |
| `0x22` | `FILE_CHUNK` | Both | Binary: `[1B idLen][idUtf8][8B offset BE][raw chunk bytes]` |
| `0x23` | `FILE_ACK` | Both | JSON `{ "transferId": string, "receivedBytes": int64, "complete": bool, "verified": bool?, "error": string? }` |
| `0x24` | `FILE_CANCEL` | Both | JSON `{ "transferId": string, "reason": string? }` |
| `0x30` | `NOTIFICATION_POST` | Phone→Mac | JSON `{ "key": string, "packageName": string, "appName": string, "title": string, "text": string, "ts": int64, "canReply": bool }` |
| `0x31` | `NOTIFICATION_REMOVE` | Both | JSON `{ "key": string }` |
| `0x32` | `NOTIFICATION_REPLY` | Mac→Phone | JSON `{ "key": string, "text": string }` |
| `0x40` | `SMS_LIST_REQ` | Mac→Phone | JSON `{ "limit": int }` |
| `0x41` | `SMS_LIST_RES` | Phone→Mac | JSON `{ "threads": [{ "threadId": int64, "address": string, "displayName": string, "snippet": string, "ts": int64, "unread": bool }] }` |
| `0x42` | `SMS_MESSAGES_REQ` | Mac→Phone | JSON `{ "threadId": int64, "limit": int }` |
| `0x43` | `SMS_MESSAGES_RES` | Phone→Mac | JSON `{ "threadId": int64, "messages": [{ "id": int64, "address": string, "body": string, "ts": int64, "incoming": bool }] }` |
| `0x44` | `SMS_SEND_REQ` | Mac→Phone | JSON `{ "address": string, "body": string, "requestId": string }` |
| `0x45` | `SMS_SEND_RES` | Phone→Mac | JSON `{ "requestId": string, "ok": bool, "error": string? }` |
| `0x50` | `PHOTOS_LIST_REQ` | Mac→Phone | JSON `{ "limit": int }` (default 200) |
| `0x51` | `PHOTOS_LIST_RES` | Phone→Mac | JSON `{ "photos": [{ "id": string, "name": string, "mime": string, "width": int, "height": int, "size": int64, "ts": int64 }] }` |
| `0x52` | `PHOTO_THUMB_REQ` | Mac→Phone | JSON `{ "id": string, "maxDim": int }` |
| `0x53` | `PHOTO_THUMB_RES` | Phone→Mac | Binary: `[4B jsonLen][json: {id,mime,ok,error?}][jpeg bytes]` |
| `0x54` | `PHOTO_FULL_REQ` | Mac→Phone | JSON `{ "id": string }` (Phone responds via `FILE_OFFER` / `FILE_CHUNK` or `PHOTO_FULL_RES`) |
| `0x55` | `PHOTO_FULL_RES` | Phone→Mac | Binary: `[4B jsonLen][json: {id,name,mime,ok,error?}][raw bytes]` (for images <= 1.8 MiB) or starts `FILE_OFFER` with `batchId="photo:<id>"` |
| `0x60` | `MEDIA_STATE` | Phone→Mac | JSON `{ "active": bool, "playing": bool, "title": string, "artist": string, "album": string, "appName": string, "durationMs": int64, "positionMs": int64, "volume": int, "maxVolume": int, "artworkB64": string? }` |
| `0x61` | `MEDIA_COMMAND` | Mac→Phone | JSON `{ "action": "play"|"pause"|"toggle"|"next"|"prev"|"seek"|"volume", "value": int64? }` |
| `0x70` | `LOCK_MAC` | Phone→Mac | JSON `{ "reason": "manual"|"proximity" }` |
| `0x80` | `SCREEN_REQ` | Mac→Phone | JSON `{ "port": int, "salt": base64 }` asks to share the screen, or `{ "cancel": true }`. LAN only, and only to a phone whose `DEVICE_STATUS` has `"screenShare": true` |
| `0x81` | `SCREEN_STATE` | Phone→Mac | JSON `{ "state": "declined"|"controlOff"|"controlOn" }` |
| `0x82` | `DISPLAY_REQ` | Mac→Phone | The same JSON as `SCREEN_REQ`, but asks the phone to be a display of the Mac. LAN only, and only to a phone whose `DEVICE_STATUS` has `"macDisplay": true` |

A share itself runs over its own TCP connection from the phone to `port` on the Mac: encrypted H.264 one way, clicks and swipes the other. The wire format and test vectors are in `screen-share.json`.

As a display, the phone connects in the same way, but the video goes from the Mac to the phone. The phone first sends the size it wants, and then the same packet again for each picture it has taken. The Mac leaves at most 3 pictures unanswered.

## 5. Path Sanitization Rules (File Transfers)

All `relativePath` values received over `FILE_OFFER` MUST be sanitized before writing to disk:
- Normalize `\` to `/`.
- Strip leading `/`.
- Split on `/`, reject empty segments, `.` and `..`, and any segment containing NUL (`\0`) or control characters (`< 0x20`).
- Replace `:` with `_`.
- If the resulting path has zero valid segments, fall back to `"unnamed_file"`.
- Confirm canonical target path stays strictly inside the downloads root directory.

## 6. Service Discovery

- **Bonjour / mDNS**: `_linkmydroid._tcp.`
- **Default TCP port**: `47821`
- **Instance name**: `LinkMyDroid <pairIdPrefix8>`
- **TXT records**: `pid=<pairIdPrefix8>`, `v=1`, `name=<macName>`
