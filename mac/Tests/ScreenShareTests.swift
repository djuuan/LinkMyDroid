import CryptoKit
import Foundation
import XCTest

final class ScreenShareTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Packet: Decodable { let counter: UInt64, packet: Data }
        struct Command: Decodable { let counter: UInt64, kind: UInt8, x: Double, y: Double, packet: Data }
        let pairingKey: Data, salt: Data, key: Data, plaintext: Data, packets: [Packet], controlKey: Data, commands: [Command]
    }

    private func vectors() throws -> Vectors {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: root.appendingPathComponent("protocol/screen-share.json")))
    }

    func testOpensTheSharedVectors() throws {
        let v = try vectors()
        let key = ScreenShareWire.sessionKey(pairingKey: v.pairingKey, salt: v.salt)
        XCTAssertEqual(key.withUnsafeBytes { Data($0) }, v.key)
        for p in v.packets { XCTAssertEqual(ScreenShareWire.open(p.packet, key: key, counter: p.counter), v.plaintext) }
    }

    func testSealsCommandsLikeTheSharedVectors() throws {
        let v = try vectors()
        let key = ScreenShareWire.controlKey(sessionKey: SymmetricKey(data: v.key))
        XCTAssertEqual(key.withUnsafeBytes { Data($0) }, v.controlKey)
        for c in v.commands {
            let command = try XCTUnwrap(ScreenShareWire.Command(rawValue: c.kind))
            let point = CGPoint(x: c.x / 65535, y: c.y / 65535)
            XCTAssertEqual(ScreenShareWire.seal(command, at: point, key: key, counter: c.counter), c.packet)
        }
        // A pointer that left the picture stays at its edge.
        XCTAssertEqual(ScreenShareWire.seal(.down, at: CGPoint(x: -3, y: 9), key: key, counter: 0), v.commands[0].packet)
    }

    func testRefusesReplayedAndChangedPackets() throws {
        let v = try vectors()
        let key = SymmetricKey(data: v.key)
        XCTAssertNil(ScreenShareWire.open(v.packets[0].packet, key: key, counter: 1))
        var changed = v.packets[0].packet
        changed[0] ^= 1
        XCTAssertNil(ScreenShareWire.open(changed, key: key, counter: 0))
        XCTAssertNil(ScreenShareWire.open(Data([1, 2, 3]), key: key, counter: 0))
    }

    func testSplitsAPictureIntoItsUnits() {
        // Long and short marks, and a zero inside a unit that is not a mark.
        let picture = Data([0, 0, 0, 1, 0x67, 1, 2, 0, 0, 0, 1, 0x68, 3, 0, 0, 1, 0x65, 0, 0, 3, 9])
        XCTAssertEqual(ScreenShareWire.units(in: picture), [Data([0x67, 1, 2]), Data([0x68, 3]), Data([0x65, 0, 0, 3, 9])])
        XCTAssertTrue(ScreenShareWire.units(in: Data()).isEmpty)
        XCTAssertTrue(ScreenShareWire.units(in: Data([1, 2, 3])).isEmpty)
    }

    func testRequestMatchesWhatThePhoneReads() throws {
        func json(_ request: ScreenRequestPayload) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? NSDictionary)
        }
        XCTAssertEqual(try json(.start(port: 51234, salt: Data([1, 2, 3]))), ["port": 51234, "salt": "AQID"])
        XCTAssertEqual(try json(.cancel), ["cancel": true])
    }
}
