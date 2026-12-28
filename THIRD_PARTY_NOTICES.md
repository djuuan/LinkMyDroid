# Third-party notices

LinkMyDroid itself is under the [MIT License](LICENSE). The released apps contain the software below, under its own licenses.

## Mac apps (LinkMyDroid and LinkMyDroid Cast)

Both apps contain the unmodified programs from the official [scrcpy 5.2](https://github.com/Genymobile/scrcpy/releases/tag/v5.2) release for macOS aarch64, signed again for the app bundle. They run as separate programs.

| Software | License | Source |
|---|---|---|
| scrcpy 5.2 | Apache-2.0 | https://github.com/Genymobile/scrcpy |
| FFmpeg 9.1 (inside scrcpy) | LGPL-2.1-or-later | https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz |
| libusb 1.0.30 (inside scrcpy) | LGPL-2.1-or-later | https://github.com/libusb/libusb |
| SDL 3.4.22 (inside scrcpy) | Zlib | https://github.com/libsdl-org/SDL |
| dav1d 1.5.5 (inside scrcpy) | BSD-2-Clause | https://code.videolan.org/videolan/dav1d |
| adb 37.0.4 (Android SDK Platform-Tools) | Apache-2.0 and others | https://android.googlesource.com/platform/packages/modules/adb |

FFmpeg and libusb are linked into the `scrcpy` program. To use your own version of them, build scrcpy with the scripts in its [`app/deps`](https://github.com/Genymobile/scrcpy/tree/v5.2/app/deps) folder and replace `Contents/Resources/scrcpy/scrcpy.app/Contents/MacOS/scrcpy` in the app, then sign the app again.

## Android app

| Software | License | Source |
|---|---|---|
| AndroidX, Jetpack Compose, CameraX | Apache-2.0 | https://android.googlesource.com/platform/frameworks/support |
| Kotlin, kotlinx.coroutines | Apache-2.0 | https://github.com/JetBrains/kotlin, https://github.com/Kotlin/kotlinx.coroutines |
| OkHttp 4.12.0, Okio | Apache-2.0 | https://github.com/square/okhttp, https://github.com/square/okio |
| ZXing core 3.5.3 | Apache-2.0 | https://github.com/zxing/zxing |
| Tink (through AndroidX Security) | Apache-2.0 | https://github.com/tink-crypto/tink-java |
| Bouncy Castle 1.79 | MIT-style Bouncy Castle License | https://www.bouncycastle.org/about/license/ |

## License texts

- Apache-2.0: https://www.apache.org/licenses/LICENSE-2.0
- LGPL-2.1: https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html
- Zlib: https://github.com/libsdl-org/SDL/blob/release-3.4.22/LICENSE.txt
- BSD-2-Clause (dav1d): https://code.videolan.org/videolan/dav1d/-/blob/1.5.5/COPYING
