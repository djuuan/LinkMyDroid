import CryptoKit
import Foundation

/// What the phone and the Mac agree on for screen sharing without ADB, and for the phone as our display; the
/// phone's side, `ScreenShare.kt`, describes it. Shared vectors: `protocol/screen-share.json`.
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
        return seal(plain, key: key, counter: counter)
    }

    /// Packet number `counter`, sealed.
    static func seal(_ plain: Data, key: SymmetricKey, counter: UInt64) -> Data? {
        guard let nonce = try? ChaChaPoly.Nonce(data: nonce(counter)),
              let box = try? ChaChaPoly.seal(plain, using: key, nonce: nonce) else { return nil }
        return box.ciphertext + box.tag
    }

    /// The picture in packet number `counter`; nil when it isn't exactly that packet of this session.
    static func open(_ packet: Data, key: SymmetricKey, counter: UInt64) -> Data? {
        guard let box = try? ChaChaPoly.SealedBox(combined: nonce(counter) + packet) else { return nil }
        return try? ChaChaPoly.open(box, using: key)
    }

    /// kind (u8), x and y (u16 BE), and the seal's tag.
    static let commandSize = 5 + 16

    /// The pixels a phone that is our display has for us, from its packet number `counter`; nil when it isn't
    /// exactly that packet, or no size a video can have.
    static func displaySize(in packet: Data, key: SymmetricKey, counter: UInt64) -> CGSize? {
        guard let plain = open(packet, key: key, counter: counter).map({ [UInt8]($0) }),
              plain.count == 5, plain[0] == Command.refresh.rawValue else { return nil }
        let width = Int(plain[1]) << 8 | Int(plain[2]), height = Int(plain[3]) << 8 | Int(plain[4])
        guard [width, height].allSatisfy({ (320...4096).contains($0) && $0 % 8 == 0 }) else { return nil }
        return CGSize(width: width, height: height)
    }

    /// An H.264 picture as our encoder writes it, each unit after its length, with 00 00 00 01 marks instead.
    /// `settings` go in front, so that the phone's decoder can start with this picture.
    static func marked(_ picture: Data, settings: [Data] = []) -> Data {
        let mark = Data([0, 0, 0, 1])
        var out = settings.reduce(Data()) { $0 + mark + $1 }
        var rest = picture[...]
        while rest.count > 4 {
            let length = rest.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            rest = rest.dropFirst(4)
            out += mark + rest.prefix(length)
            rest = rest.dropFirst(length)
        }
        return out
    }

    /// Our encoder's sequence settings, with the promise added that pictures come in the order to show them.
    /// Without it, a phone's decoder may hold back up to 16. Anything but the settings we expect stays as it is.
    static func inOrder(_ settings: Data) -> Data {
        let bytes = [UInt8](settings)
        guard bytes.count > 4, bytes[0] & 0x1F == 7, bytes[1] == 100, // high profile
              !zip(bytes, bytes.dropFirst()).contains(where: { $0 == 0 && $1 == 0 }) else { return settings } // no escapes
        let bits: [Bool] = bytes.flatMap { byte in (0..<8).map { (byte >> (7 - $0)) & 1 == 1 } }
        var at = 32 // after the kind, the profile and the level
        func bit() -> Bool { defer { at += 1 }; return at < bits.count && bits[at] }
        func number() -> Int { // Exp-Golomb
            var zeros = 0
            while zeros < 31, !bit() { zeros += 1 }
            return (0..<zeros).reduce(1) { value, _ in value * 2 + (bit() ? 1 : 0) } - 1
        }
        _ = number()
        guard number() == 1, number() == 0, number() == 0, !bit(), !bit() else { return settings } // 4:2:0, 8 bits
        _ = number()
        guard number() == 0 else { return settings } // how pictures are numbered
        _ = number()
        let kept = number() // pictures that later ones build on
        _ = bit(); _ = number(); _ = number()
        guard bit() else { return settings } // whole pictures, not halves
        _ = bit()
        if bit() { for _ in 0..<4 { _ = number() } } // cropping
        guard bit(), !bit(), !bit() else { return settings } // there are extras, but no pixel shape or overscan
        if bit() { // colours
            at += 4
            if bit() { at += 24 }
        }
        guard !bit(), !bit(), !bit(), !bit() else { return settings } // no chroma place, clock or buffer model
        _ = bit()
        guard !bit(), at < bits.count else { return settings } // the promise, not there yet
        func code(_ value: Int) -> [Bool] {
            let digits = String(value + 1, radix: 2)
            return Array(repeating: false, count: digits.count - 1) + digits.map { $0 == "1" }
        }
        var out = Array(bits.prefix(at - 1)) + [true, true]
        for limit in [0, 0, 16, 16] { out += code(limit) } // none on sizes and motion
        out += code(0) + code(kept) // pictures out of order, and pictures to keep
        out.append(true) // the end
        while out.count % 8 != 0 { out.append(false) }
        return Data(stride(from: 0, to: out.count, by: 8).map { start in
            out[start..<start + 8].reduce(UInt8(0)) { $0 << 1 | ($1 ? 1 : 0) }
        })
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
