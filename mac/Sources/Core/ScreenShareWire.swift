import CryptoKit
import Foundation

/// What the phone and the Mac agree on for screen sharing without ADB; the phone's side, `ScreenShare.kt`,
/// describes it. Shared vectors: `protocol/screen-share.json`.
enum ScreenShareWire {
    /// The key for one session, so its packet counter can start at zero.
    static func sessionKey(pairingKey: Data, salt: Data) -> SymmetricKey {
        hmac(salt + Data("screen".utf8), SymmetricKey(data: pairingKey))
    }

    /// The key for our own direction: both count from zero, and one key may never seal two packets with one number.
    static func controlKey(sessionKey: SymmetricKey) -> SymmetricKey { hmac(Data("control".utf8), sessionKey) }

    private static func hmac(_ data: Data, _ key: SymmetricKey) -> SymmetricKey {
        SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: data, using: key)))
    }

    private static func nonce(_ counter: UInt64) -> Data {
        Data(count: 4) + withUnsafeBytes(of: counter.bigEndian) { Data($0) }
    }

    /// What the phone does for us; the raw values are the wire's.
    enum Command: UInt8 { case refresh, down, move, up, back, home }

    /// Command number `counter`, sealed. `point` goes from 0,0 at the picture's top left to 1,1.
    static func seal(_ command: Command, at point: CGPoint, key: SymmetricKey, counter: UInt64) -> Data? {
        var plain = Data([command.rawValue])
        for side in [point.x, point.y] {
            withUnsafeBytes(of: UInt16((min(max(side, 0), 1) * 65535).rounded()).bigEndian) { plain.append(contentsOf: $0) }
        }
        guard let nonce = try? ChaChaPoly.Nonce(data: nonce(counter)),
              let box = try? ChaChaPoly.seal(plain, using: key, nonce: nonce) else { return nil }
        return box.ciphertext + box.tag
    }

    /// The picture in packet number `counter`; nil when it isn't exactly that packet of this session.
    static func open(_ packet: Data, key: SymmetricKey, counter: UInt64) -> Data? {
        guard let box = try? ChaChaPoly.SealedBox(combined: nonce(counter) + packet) else { return nil }
        return try? ChaChaPoly.open(box, using: key)
    }

    /// The units of an H.264 picture as the phone's encoder writes it, each after a 00 00 01 mark.
    static func units(in picture: Data) -> [Data] {
        let bytes = [UInt8](picture)
        var units: [Data] = [], start: Int?
        var i = 0
        while i + 2 < bytes.count {
            guard bytes[i + 2] <= 1 else { i += 3; continue }
            guard bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 else { i += 1; continue }
            if let start { units.append(unit(bytes[start..<i])) }
            start = i + 3
            i += 3
        }
        if let start { units.append(unit(bytes[start...])) }
        return units.filter { !$0.isEmpty }
    }

    /// Zeros at the end belong to the next mark; a unit itself never ends in one.
    private static func unit(_ bytes: ArraySlice<UInt8>) -> Data {
        Data(bytes.prefix((bytes.lastIndex { $0 != 0 } ?? bytes.startIndex - 1) + 1 - bytes.startIndex))
    }
}
