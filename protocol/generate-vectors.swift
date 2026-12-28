#!/usr/bin/env swift
import CryptoKit
import Foundation

struct CryptoVectors: Codable {
    let masterKeyHex: String
    let masterKeyBase64Url: String
    let pairId: String
    let macToPhoneKeyHex: String
    let phoneToMacKeyHex: String
    let relayRoomId: String
}

struct FrameVector: Codable {
    let name: String
    let direction: UInt8
    let frameType: UInt8
    let epoch: UInt32
    let seq: UInt64
    let plaintextHex: String
    let wireHex: String
}

struct PathVector: Codable {
    let input: String
    let expected: String
}

struct ProtocolVectors: Codable {
    let version: Int
    let crypto: CryptoVectors
    let frames: [FrameVector]
    let pathSanitization: [PathVector]
}

extension Data {
    init?(hex: String) {
        let chars = Array(hex)
        guard chars.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(chars.count / 2)
        for i in stride(from: 0, to: chars.count, by: 2) {
            guard let b = UInt8(String(chars[i...i+1]), radix: 16) else { return nil }
            bytes.append(b)
        }
        self.init(bytes)
    }

    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }

    var base64UrlString: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

func appendUInt32BE(_ v: UInt32, to data: inout Data) {
    var be = v.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

func appendUInt64BE(_ v: UInt64, to data: inout Data) {
    var be = v.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

func encodeFrame(
    key: SymmetricKey,
    direction: UInt8,
    frameType: UInt8,
    epoch: UInt32,
    seq: UInt64,
    plaintext: Data
) throws -> Data {
    var aad = Data("LMD1".utf8)
    aad.append(direction)
    aad.append(frameType)
    appendUInt32BE(epoch, to: &aad)
    appendUInt64BE(seq, to: &aad)

    var nonceData = Data()
    appendUInt32BE(epoch, to: &nonceData)
    appendUInt64BE(seq, to: &nonceData)
    let nonce = try ChaChaPoly.Nonce(data: nonceData)

    let sealed = try ChaChaPoly.seal(plaintext, using: key, nonce: nonce, authenticating: aad)
    let bodyLen = UInt32(aad.count + sealed.ciphertext.count + sealed.tag.count)
    var wire = Data()
    appendUInt32BE(bodyLen, to: &wire)
    wire.append(aad)
    wire.append(sealed.ciphertext)
    wire.append(sealed.tag)
    return wire
}

let masterKeyHex = "00112233445566778899aabbccddeeff102132435465768798a9bacbdcedfe0f"
let masterKeyData = Data(hex: masterKeyHex)!
let masterKey = SymmetricKey(data: masterKeyData)
let pairId = "a1b2c3d4e5f60718293a4b5c6d7e8f90"
let salt = Data("LMD1:\(pairId)".utf8)

let macToPhone = HKDF<SHA256>.deriveKey(
    inputKeyMaterial: masterKey,
    salt: salt,
    info: Data("mac->phone".utf8),
    outputByteCount: 32
)
let phoneToMac = HKDF<SHA256>.deriveKey(
    inputKeyMaterial: masterKey,
    salt: salt,
    info: Data("phone->mac".utf8),
    outputByteCount: 32
)
let macToPhoneData = macToPhone.withUnsafeBytes { Data($0) }
let phoneToMacData = phoneToMac.withUnsafeBytes { Data($0) }

let roomMac = HMAC<SHA256>.authenticationCode(
    for: Data("LMD1:relay-room:\(pairId)".utf8),
    using: masterKey
)
let relayRoomId = Data(roomMac).hexString

let clipText = "Hello from LinkMyDroid!"
let clipHash = Data(SHA256.hash(data: Data(clipText.utf8))).hexString
let clipPlain = Data("{\"id\":\"clip-001\",\"text\":\"\(clipText)\",\"sha256\":\"\(clipHash)\",\"ts\":1798272000000}".utf8)
let pingPlain = Data("{\"ts\":1798272000123}".utf8)

let wire1 = try encodeFrame(key: macToPhone, direction: 1, frameType: 0x10, epoch: 0x12345678, seq: 1, plaintext: clipPlain)
let wire2 = try encodeFrame(key: phoneToMac, direction: 2, frameType: 0x01, epoch: 0xDEADBEEF, seq: 42, plaintext: pingPlain)

let vectors = ProtocolVectors(
    version: 1,
    crypto: CryptoVectors(
        masterKeyHex: masterKeyHex,
        masterKeyBase64Url: masterKeyData.base64UrlString,
        pairId: pairId,
        macToPhoneKeyHex: macToPhoneData.hexString,
        phoneToMacKeyHex: phoneToMacData.hexString,
        relayRoomId: relayRoomId
    ),
    frames: [
        FrameVector(
            name: "mac_to_phone_clipboard_text",
            direction: 1,
            frameType: 0x10,
            epoch: 0x12345678,
            seq: 1,
            plaintextHex: clipPlain.hexString,
            wireHex: wire1.hexString
        ),
        FrameVector(
            name: "phone_to_mac_ping",
            direction: 2,
            frameType: 0x01,
            epoch: 0xDEADBEEF,
            seq: 42,
            plaintextHex: pingPlain.hexString,
            wireHex: wire2.hexString
        ),
    ],
    pathSanitization: [
        PathVector(input: "photos/vacation/img.jpg", expected: "photos/vacation/img.jpg"),
        PathVector(input: "../../../etc/passwd", expected: "etc/passwd"),
        PathVector(input: "\\windows\\path\\..\\file.txt", expected: "windows/path/file.txt"),
        PathVector(input: "/leading/slash/./doc.pdf", expected: "leading/slash/doc.pdf"),
        PathVector(input: "weird:name/sub:dir/a.txt", expected: "weird_name/sub_dir/a.txt"),
        PathVector(input: "../../..", expected: "unnamed_file"),
        PathVector(input: "", expected: "unnamed_file"),
    ]
)

let enc = JSONEncoder()
enc.outputFormatting = [.prettyPrinted, .sortedKeys]
let jsonData = try enc.encode(vectors)
let scriptDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let outUrl = scriptDir.appendingPathComponent("vectors.json")
try jsonData.write(to: outUrl)
print("Wrote \(outUrl.path)")
