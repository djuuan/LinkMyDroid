import CryptoKit
import Foundation

public enum LMDDirection: UInt8, Sendable {
    case macToPhone = 1
    case phoneToMac = 2
}

public enum LMDFrameType: UInt8, Sendable {
    case ping = 0x01
    case pong = 0x02
    case deviceStatus = 0x03

    case clipboardText = 0x10
    case clipboardImage = 0x11

    case fileOffer = 0x20
    case fileResume = 0x21
    case fileChunk = 0x22
    case fileAck = 0x23
    case fileCancel = 0x24

    case notificationPost = 0x30
    case notificationRemove = 0x31
    case notificationReply = 0x32

    case smsListReq = 0x40
    case smsListRes = 0x41
    case smsMessagesReq = 0x42
    case smsMessagesRes = 0x43
    case smsSendReq = 0x44
    case smsSendRes = 0x45

    case photosListReq = 0x50
    case photosListRes = 0x51
    case photoThumbReq = 0x52
    case photoThumbRes = 0x53
    case photoFullReq = 0x54
    case photoFullRes = 0x55

    case mediaState = 0x60
    case mediaCommand = 0x61

    case lockMac = 0x70

    case screenReq = 0x80
    case screenState = 0x81
    case displayReq = 0x82
}

public enum LMDProtocolError: Error, Sendable, Equatable {
    case invalidKeyLength
    case frameTooShort
    case frameTooLarge
    case badMagic
    case invalidDirection
    case unknownFrameType(UInt8)
    case replayDetected
    case decryptionFailed
    case malformedBinaryPayload
}

public struct LMDDerivedKeys: Sendable {
    public let macToPhone: SymmetricKey
    public let phoneToMac: SymmetricKey
    public let relayRoomId: String

    public init(masterKey: Data, pairId: String) throws {
        guard masterKey.count == 32 else { throw LMDProtocolError.invalidKeyLength }
        let ikm = SymmetricKey(data: masterKey)
        let salt = Data("LMD1:\(pairId)".utf8)
        self.macToPhone = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data("mac->phone".utf8),
            outputByteCount: 32
        )
        self.phoneToMac = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data("phone->mac".utf8),
            outputByteCount: 32
        )
        let mac = HMAC<SHA256>.authenticationCode(
            for: Data("LMD1:relay-room:\(pairId)".utf8),
            using: ikm
        )
        self.relayRoomId = Data(mac).lmdHexString
    }

    public func key(for direction: LMDDirection) -> SymmetricKey {
        switch direction {
        case .macToPhone: return macToPhone
        case .phoneToMac: return phoneToMac
        }
    }
}

public struct LMDDecodedFrame: Sendable {
    public let direction: LMDDirection
    public let frameType: LMDFrameType
    public let epoch: UInt32
    public let seq: UInt64
    public let payload: Data
}

public enum LMDCodec {
    public static let magic = Data("LMD1".utf8)
    public static let maxFrameBytes = 2 * 1024 * 1024
    public static let headerSize = 18
    public static let tagSize = 16

    public static func encodeFrame(
        keys: LMDDerivedKeys,
        direction: LMDDirection,
        frameType: LMDFrameType,
        epoch: UInt32,
        seq: UInt64,
        plaintext: Data
    ) throws -> Data {
        var aad = Data(capacity: headerSize)
        aad.append(magic)
        aad.append(direction.rawValue)
        aad.append(frameType.rawValue)
        aad.appendBigEndian(epoch)
        aad.appendBigEndian(seq)

        var nonceBytes = Data(capacity: 12)
        nonceBytes.appendBigEndian(epoch)
        nonceBytes.appendBigEndian(seq)
        let nonce = try ChaChaPoly.Nonce(data: nonceBytes)

        let sealed = try ChaChaPoly.seal(
            plaintext,
            using: keys.key(for: direction),
            nonce: nonce,
            authenticating: aad
        )
        let bodyLen = UInt32(aad.count + sealed.ciphertext.count + sealed.tag.count)
        guard Int(bodyLen) <= maxFrameBytes else { throw LMDProtocolError.frameTooLarge }

        var wire = Data(capacity: 4 + Int(bodyLen))
        wire.appendBigEndian(bodyLen)
        wire.append(aad)
        wire.append(sealed.ciphertext)
        wire.append(sealed.tag)
        return wire
    }

    /// Decodes a single complete frame INCLUDING its 4-byte length prefix.
    public static func decodeWireFrame(
        _ wire: Data,
        keys: LMDDerivedKeys,
        expectedDirection: LMDDirection? = nil
    ) throws -> LMDDecodedFrame {
        guard wire.count >= 4 + headerSize + tagSize else { throw LMDProtocolError.frameTooShort }
        let bodyLen = Int(wire.readUInt32BE(at: 0))
        guard bodyLen <= maxFrameBytes else { throw LMDProtocolError.frameTooLarge }
        guard wire.count == 4 + bodyLen else { throw LMDProtocolError.frameTooShort }
        let s = wire.startIndex
        return try decodeFrameBody(wire.subdata(in: (s + 4)..<wire.endIndex), keys: keys, expectedDirection: expectedDirection)
    }

    /// Decodes a frame body WITHOUT the 4-byte length prefix.
    public static func decodeFrameBody(
        _ body: Data,
        keys: LMDDerivedKeys,
        expectedDirection: LMDDirection? = nil
    ) throws -> LMDDecodedFrame {
        guard body.count >= headerSize + tagSize else { throw LMDProtocolError.frameTooShort }
        guard body.count <= maxFrameBytes else { throw LMDProtocolError.frameTooLarge }
        let s = body.startIndex
        let aad = body.subdata(in: s..<(s + headerSize))
        guard aad.prefix(4) == magic else { throw LMDProtocolError.badMagic }

        guard let dir = LMDDirection(rawValue: aad[aad.startIndex + 4]) else { throw LMDProtocolError.invalidDirection }
        if let expected = expectedDirection, dir != expected {
            throw LMDProtocolError.invalidDirection
        }
        guard let fType = LMDFrameType(rawValue: aad[aad.startIndex + 5]) else {
            throw LMDProtocolError.unknownFrameType(aad[aad.startIndex + 5])
        }

        let epoch = aad.readUInt32BE(at: 6)
        let seq = aad.readUInt64BE(at: 10)

        var nonceBytes = Data(capacity: 12)
        nonceBytes.appendBigEndian(epoch)
        nonceBytes.appendBigEndian(seq)

        let cipherEnd = body.endIndex - tagSize
        let ciphertext = body.subdata(in: (s + headerSize)..<cipherEnd)
        let tag = body.subdata(in: cipherEnd..<body.endIndex)

        do {
            let nonce = try ChaChaPoly.Nonce(data: nonceBytes)
            let box = try ChaChaPoly.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            let plaintext = try ChaChaPoly.open(box, using: keys.key(for: dir), authenticating: aad)
            return LMDDecodedFrame(direction: dir, frameType: fType, epoch: epoch, seq: seq, payload: plaintext)
        } catch {
            throw LMDProtocolError.decryptionFailed
        }
    }

    // MARK: - Binary Envelope Helpers

    /// Encodes `[4B jsonLen BE][jsonUTF8][rawBytes]`.
    public static func packBinaryEnvelope(json: Data, binary: Data) -> Data {
        var out = Data(capacity: 4 + json.count + binary.count)
        out.appendBigEndian(UInt32(json.count))
        out.append(json)
        out.append(binary)
        return out
    }

    public static func unpackBinaryEnvelope(_ data: Data) throws -> (json: Data, binary: Data) {
        guard data.count >= 4 else { throw LMDProtocolError.malformedBinaryPayload }
        let jsonLen = Int(data.readUInt32BE(at: 0))
        guard 4 + jsonLen <= data.count else { throw LMDProtocolError.malformedBinaryPayload }
        let s = data.startIndex
        let json = data.subdata(in: (s + 4)..<(s + 4 + jsonLen))
        let bin = data.subdata(in: (s + 4 + jsonLen)..<data.endIndex)
        return (json, bin)
    }

    /// Encodes `FILE_CHUNK`: `[1B idLen][idUtf8][8B offset BE][chunkBytes]`.
    public static func packFileChunk(transferId: String, offset: UInt64, chunk: Data) -> Data {
        let idData = Data(transferId.utf8.prefix(255))
        var out = Data(capacity: 1 + idData.count + 8 + chunk.count)
        out.append(UInt8(idData.count))
        out.append(idData)
        out.appendBigEndian(offset)
        out.append(chunk)
        return out
    }

    public static func unpackFileChunk(_ data: Data) throws -> (transferId: String, offset: UInt64, chunk: Data) {
        guard data.count >= 10 else { throw LMDProtocolError.malformedBinaryPayload }
        let s = data.startIndex
        let idLen = Int(data[s])
        guard 1 + idLen + 8 <= data.count else { throw LMDProtocolError.malformedBinaryPayload }
        let idData = data.subdata(in: (s + 1)..<(s + 1 + idLen))
        guard let tid = String(data: idData, encoding: .utf8), !tid.isEmpty else {
            throw LMDProtocolError.malformedBinaryPayload
        }
        let offset = data.readUInt64BE(at: 1 + idLen)
        let chunk = data.subdata(in: (s + 1 + idLen + 8)..<data.endIndex)
        return (tid, offset, chunk)
    }

    // MARK: - Path Sanitization

    public static func sanitizeRelativePath(_ raw: String) -> String {
        let normalized = raw.replacingOccurrences(of: "\\", with: "/")
        var parts: [String] = []
        for seg in normalized.split(separator: "/") {
            let s = String(seg)
            if s.isEmpty || s == "." || s == ".." { continue }
            if s.unicodeScalars.contains(where: { $0.value < 0x20 }) { continue }
            let clean = s.replacingOccurrences(of: ":", with: "_")
            if !clean.isEmpty {
                parts.append(clean)
            }
        }
        return parts.isEmpty ? "unnamed_file" : parts.joined(separator: "/")
    }
}

/// Incremental TCP stream deframer for length-prefixed LMD1 frames.
public struct LMDStreamDeframer: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var bodies: [Data] = []
        while buffer.count >= 4 {
            let bodyLen = Int(buffer.readUInt32BE(at: 0))
            guard bodyLen <= LMDCodec.maxFrameBytes else {
                buffer.removeAll()
                throw LMDProtocolError.frameTooLarge
            }
            guard buffer.count >= 4 + bodyLen else { break }
            let s = buffer.startIndex
            let body = buffer.subdata(in: (s + 4)..<(s + 4 + bodyLen))
            buffer.removeFirst(4 + bodyLen)
            bodies.append(body)
        }
        return bodies
    }

    public mutating func reset() {
        buffer.removeAll(keepingCapacity: false)
    }
}

// MARK: - Typed Wire Payloads

public struct PingPongPayload: Codable, Sendable {
    public let ts: Int64
    public init(ts: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) { self.ts = ts }
}

public struct DeviceStatusPayload: Codable, Sendable {
    public let deviceName: String
    public let batteryLevel: Int
    public let isCharging: Bool
    public let adbPort: Int?
    public let ipAddress: String?
    /// Phone apps without it drop the connection on a `screenReq`, so never send them one.
    public var screenShare: Bool?
    /// The same, for a `displayReq`.
    public var macDisplay: Bool?
}

public struct ClipboardTextPayload: Codable, Sendable {
    public let id: String
    public let text: String
    public let sha256: String
    public let ts: Int64
}

public struct ClipboardImageMeta: Codable, Sendable {
    public let id: String
    public let mime: String
    public let sha256: String
    public let ts: Int64
}

public struct FileOfferPayload: Codable, Sendable {
    public let transferId: String
    public let relativePath: String
    public let fileName: String
    public let totalBytes: Int64
    public let chunkSize: Int
    public let sha256: String
    public let batchId: String?
    public let batchTotal: Int?
}

public struct FileResumePayload: Codable, Sendable {
    public let transferId: String
    public let offset: Int64
    public let accepted: Bool
    public let reason: String?
}

public struct FileAckPayload: Codable, Sendable {
    public let transferId: String
    public let receivedBytes: Int64
    public let complete: Bool
    public let verified: Bool?
    public let error: String?
}

public struct FileCancelPayload: Codable, Sendable {
    public let transferId: String
    public let reason: String?
}

public struct NotificationPostPayload: Codable, Sendable, Identifiable {
    public var id: String { key }
    public let key: String
    public let packageName: String
    public let appName: String
    public let title: String
    public let text: String
    public let ts: Int64
    public let canReply: Bool
    public let appIconB64: String?

    /// Empty when the title only repeats the app name, as Facebook's does; the app name is always shown next to it.
    public var distinctTitle: String {
        title.caseInsensitiveCompare(appName) == .orderedSame ? "" : title
    }

    public init(
        key: String,
        packageName: String,
        appName: String,
        title: String,
        text: String,
        ts: Int64,
        canReply: Bool,
        appIconB64: String? = nil
    ) {
        self.key = key
        self.packageName = packageName
        self.appName = appName
        self.title = title
        self.text = text
        self.ts = ts
        self.canReply = canReply
        self.appIconB64 = appIconB64
    }
}

public struct NotificationRemovePayload: Codable, Sendable {
    public let key: String
}

public struct NotificationReplyPayload: Codable, Sendable {
    public let key: String
    public let text: String
}

public struct SmsListReqPayload: Codable, Sendable {
    public let limit: Int
}

public struct SmsThreadItem: Codable, Sendable, Identifiable, Hashable {
    public var id: Int64 { threadId }
    public let threadId: Int64
    public let address: String
    public let displayName: String
    public let snippet: String
    public let ts: Int64
    public let unread: Bool
}

public struct SmsListResPayload: Codable, Sendable {
    public let threads: [SmsThreadItem]
}

public struct SmsMessagesReqPayload: Codable, Sendable {
    public let threadId: Int64
    public let limit: Int
}

public struct SmsMessageItem: Codable, Sendable, Identifiable, Hashable {
    public let id: Int64
    public let address: String
    public let body: String
    public let ts: Int64
    public let incoming: Bool
}

public struct SmsMessagesResPayload: Codable, Sendable {
    public let threadId: Int64
    public let messages: [SmsMessageItem]
}

public struct SmsSendReqPayload: Codable, Sendable {
    public let address: String
    public let body: String
    public let requestId: String
}

public struct SmsSendResPayload: Codable, Sendable {
    public let requestId: String
    public let ok: Bool
    public let error: String?
}

public struct PhotosListReqPayload: Codable, Sendable {
    public let limit: Int
}

public struct PhotoItem: Codable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let mime: String
    public let width: Int
    public let height: Int
    public let size: Int64
    public let ts: Int64
}

public struct PhotosListResPayload: Codable, Sendable {
    public let photos: [PhotoItem]
}

public struct PhotoThumbReqPayload: Codable, Sendable {
    public let id: String
    public let maxDim: Int
}

public struct PhotoThumbMeta: Codable, Sendable {
    public let id: String
    public let mime: String
    public let ok: Bool
    public let error: String?
}

public struct PhotoFullReqPayload: Codable, Sendable {
    public let id: String
}

public struct PhotoFullMeta: Codable, Sendable {
    public let id: String
    public let name: String
    public let mime: String
    public let ok: Bool
    public let error: String?
}

public struct MediaStatePayload: Codable, Sendable, Equatable {
    public let active: Bool
    public let playing: Bool
    public let title: String
    public let artist: String
    public let album: String
    public let appName: String
    public let durationMs: Int64
    public let positionMs: Int64
    public let volume: Int
    public let maxVolume: Int
    public let artworkB64: String?

    /// False for a player that is open but has nothing loaded; those report no title.
    public var hasTrack: Bool { active && (playing || !title.isEmpty) }

    /// How far into the track, 0 to 1, `elapsed` seconds after this state arrived; nil when the length is unknown.
    /// shortcut: assumes normal speed, send the playback speed if sped-up podcasts drift too much between updates.
    public func progress(after elapsed: TimeInterval) -> Double? {
        guard durationMs > 0, positionMs >= 0 else { return nil }
        let position = Double(positionMs) + (playing ? max(0, elapsed) * 1000 : 0)
        return min(position / Double(durationMs), 1)
    }

    public static let idle = MediaStatePayload(
        active: false, playing: false, title: "", artist: "", album: "",
        appName: "", durationMs: 0, positionMs: 0, volume: 0, maxVolume: 15, artworkB64: nil
    )
}

public struct MediaCommandPayload: Codable, Sendable {
    public let action: String
    public let value: Int64?
}

public struct ScreenRequestPayload: Codable, Sendable {
    public var port: UInt16?
    public var salt: Data?
    public var cancel: Bool?

    static func start(port: UInt16, salt: Data) -> Self { .init(port: port, salt: salt) }
    static let cancel = Self(cancel: true)
}

public struct ScreenStatePayload: Codable, Sendable {
    public let state: String
}

public struct LockMacPayload: Codable, Sendable {
    public let reason: String
}

// MARK: - Data Extensions

public extension Data {
    init?(lmdHex: String) {
        let chars = Array(lmdHex)
        guard chars.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(chars.count / 2)
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let b = UInt8(String(chars[i...i+1]), radix: 16) else { return nil }
            bytes.append(b)
        }
        self.init(bytes)
    }

    var lmdHexString: String {
        map { String(format: "%02x", $0) }.joined()
    }

    var lmdBase64Url: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(lmdBase64Url: String) {
        var b64 = lmdBase64Url
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64.append("=") }
        self.init(base64Encoded: b64)
    }

    var lmdSha256Hex: String {
        Data(SHA256.hash(data: self)).lmdHexString
    }

    mutating func appendBigEndian(_ value: UInt32) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }

    mutating func appendBigEndian(_ value: UInt64) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }

    func readUInt32BE(at offset: Int) -> UInt32 {
        let b0 = UInt32(self[startIndex + offset]) << 24
        let b1 = UInt32(self[startIndex + offset + 1]) << 16
        let b2 = UInt32(self[startIndex + offset + 2]) << 8
        let b3 = UInt32(self[startIndex + offset + 3])
        return b0 | b1 | b2 | b3
    }

    func readUInt64BE(at offset: Int) -> UInt64 {
        let hi = UInt64(readUInt32BE(at: offset)) << 32
        let lo = UInt64(readUInt32BE(at: offset + 4))
        return hi | lo
    }
}
