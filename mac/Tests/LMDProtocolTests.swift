import Foundation
import XCTest

private struct TestVectorsFile: Codable {
    struct CryptoPart: Codable {
        let masterKeyHex: String
        let masterKeyBase64Url: String
        let pairId: String
        let macToPhoneKeyHex: String
        let phoneToMacKeyHex: String
        let relayRoomId: String
    }
    struct FramePart: Codable {
        let name: String
        let direction: UInt8
        let frameType: UInt8
        let epoch: UInt32
        let seq: UInt64
        let plaintextHex: String
        let wireHex: String
    }
    struct PathPart: Codable {
        let input: String
        let expected: String
    }
    let version: Int
    let crypto: CryptoPart
    let frames: [FramePart]
    let pathSanitization: [PathPart]
}

final class LMDProtocolTests: XCTestCase {
    private func loadVectors() throws -> TestVectorsFile {
        let thisFile = URL(fileURLWithPath: #filePath)
        let appRoot = thisFile.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let vectorsURL = appRoot.appendingPathComponent("protocol/vectors.json")
        let data = try Data(contentsOf: vectorsURL)
        return try JSONDecoder().decode(TestVectorsFile.self, from: data)
    }

    func testCanonicalProtocolVectors() throws {
        let vec = try loadVectors()
        let masterKey = try XCTUnwrap(Data(lmdHex: vec.crypto.masterKeyHex))
        XCTAssertEqual(masterKey.lmdBase64Url, vec.crypto.masterKeyBase64Url)

        let keys = try LMDDerivedKeys(masterKey: masterKey, pairId: vec.crypto.pairId)
        XCTAssertEqual(keys.macToPhone.withUnsafeBytes { Data($0) }.lmdHexString, vec.crypto.macToPhoneKeyHex)
        XCTAssertEqual(keys.phoneToMac.withUnsafeBytes { Data($0) }.lmdHexString, vec.crypto.phoneToMacKeyHex)
        XCTAssertEqual(keys.relayRoomId, vec.crypto.relayRoomId)

        for fv in vec.frames {
            let dir = try XCTUnwrap(LMDDirection(rawValue: fv.direction))
            let ftype = try XCTUnwrap(LMDFrameType(rawValue: fv.frameType))
            let plain = try XCTUnwrap(Data(lmdHex: fv.plaintextHex))
            let expectedWire = try XCTUnwrap(Data(lmdHex: fv.wireHex))

            let encoded = try LMDCodec.encodeFrame(
                keys: keys, direction: dir, frameType: ftype,
                epoch: fv.epoch, seq: fv.seq, plaintext: plain
            )
            XCTAssertEqual(encoded, expectedWire, "Encode mismatch for \(fv.name)")

            let decoded = try LMDCodec.decodeWireFrame(expectedWire, keys: keys, expectedDirection: dir)
            XCTAssertEqual(decoded.frameType, ftype)
            XCTAssertEqual(decoded.epoch, fv.epoch)
            XCTAssertEqual(decoded.seq, fv.seq)
            XCTAssertEqual(decoded.payload, plain)
        }

        for pv in vec.pathSanitization {
            XCTAssertEqual(LMDCodec.sanitizeRelativePath(pv.input), pv.expected)
        }
    }

    func testStreamDeframerSplitsFragmentedAndCoalescedFrames() throws {
        let vec = try loadVectors()
        let masterKey = try XCTUnwrap(Data(lmdHex: vec.crypto.masterKeyHex))
        let keys = try LMDDerivedKeys(masterKey: masterKey, pairId: vec.crypto.pairId)

        let f1 = try LMDCodec.encodeFrame(keys: keys, direction: .macToPhone, frameType: .ping, epoch: 7, seq: 1, plaintext: Data("{\"ts\":1}".utf8))
        let f2 = try LMDCodec.encodeFrame(keys: keys, direction: .macToPhone, frameType: .pong, epoch: 7, seq: 2, plaintext: Data("{\"ts\":2}".utf8))
        let combined = f1 + f2

        var deframer = LMDStreamDeframer()
        var bodies: [Data] = []
        for idx in stride(from: 0, to: combined.count, by: 7) {
            let end = min(combined.count, idx + 7)
            bodies.append(contentsOf: try deframer.append(combined.subdata(in: idx..<end)))
        }
        XCTAssertEqual(bodies.count, 2)
        XCTAssertEqual(try LMDCodec.decodeFrameBody(bodies[0], keys: keys).frameType, .ping)
        XCTAssertEqual(try LMDCodec.decodeFrameBody(bodies[1], keys: keys).frameType, .pong)
    }

    func testBinaryEnvelopeAndFileChunkRoundtrip() throws {
        let meta = Data("{\"id\":\"1\"}".utf8)
        let img = Data([1, 2, 3, 4, 5])
        let packed = LMDCodec.packBinaryEnvelope(json: meta, binary: img)
        let unpacked = try LMDCodec.unpackBinaryEnvelope(packed)
        XCTAssertEqual(unpacked.json, meta)
        XCTAssertEqual(unpacked.binary, img)

        let chunkWire = LMDCodec.packFileChunk(transferId: "tx-99", offset: 65536, chunk: Data([9, 8, 7]))
        let chunk = try LMDCodec.unpackFileChunk(chunkWire)
        XCTAssertEqual(chunk.transferId, "tx-99")
        XCTAssertEqual(chunk.offset, 65536)
        XCTAssertEqual(chunk.chunk, Data([9, 8, 7]))
    }

    func testPairingQRAndShareHandoffRoundtrip() {
        let rec = PairingRecord.generateNew(macName: "Kenny Mac", relayUrl: "wss://relay.example.com/ws", relayToken: "tok123")
        let uri = rec.qrURI(lanHost: "192.168.1.50", lanPort: 47821)
        let parsed = PairingRecord.parse(qrURI: uri)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.record.pairId, rec.pairId)
        XCTAssertEqual(parsed?.record.masterKeyB64Url, rec.masterKeyB64Url)
        XCTAssertEqual(parsed?.record.bleUuid, rec.bleUuid)
        XCTAssertEqual(parsed?.record.relayUrl, "wss://relay.example.com/ws")
        XCTAssertEqual(parsed?.host, "192.168.1.50")
        XCTAssertEqual(parsed?.port, 47821)

        let urls = [URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/folder/b.png")]
        let handoff = ShareHandoff.write(urls)!
        XCTAssertFalse(handoff.absoluteString.contains("a.txt"))
        XCTAssertEqual(ShareHandoff.read(handoff), urls)
        XCTAssertTrue(ShareHandoff.read(handoff).isEmpty, "a handoff can be read once")
    }

    func testLinksCannotNameFilesToSend() {
        for link in ["linkmydroid://send-files?path=/etc/hosts",
                     "linkmydroid://send-files?id=\(UUID().uuidString)&path=/etc/hosts",
                     "linkmydroid://send-files?id=../../etc/hosts"] {
            XCTAssertTrue(ShareHandoff.read(URL(string: link)!).isEmpty, link)
        }
    }

    func testAdbDeviceParserAndScrcpyArgs() {
        let sample = """
        List of devices attached
        R5CT123456A            device usb:1-1 product:dm1q model:SM_S911B transport_id:1
        192.168.1.44:37123     device product:pixel model:Pixel_9 transport_id:2
        """
        let devs = ScreenCastManager.parseAdbDevices(sample)
        XCTAssertEqual(devs.count, 2)
        XCTAssertEqual(devs[0].model, "SM S911B")
        XCTAssertFalse(devs[0].isWireless)
        XCTAssertTrue(devs[1].isWireless)

        var opts = CastOptions()
        opts.turnScreenOff = true
        opts.forwardAudio = false
        let args = ScreenCastManager.buildScrcpyArguments(serial: "R5CT123456A", options: opts)
        XCTAssertTrue(args.contains("-s"))
        XCTAssertTrue(args.contains("--turn-screen-off"))
        XCTAssertTrue(args.contains("--no-audio"))
    }

    func testPhotosGroupByDayNewestFirst() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta")!
        func photo(_ id: String, _ iso: String) -> PhotoItem {
            let ts = Int64(ISO8601DateFormatter().date(from: iso)!.timeIntervalSince1970 * 1000)
            return PhotoItem(id: id, name: id, mime: "image/jpeg", width: 1, height: 1, size: 1, ts: ts)
        }
        let groups = PhotoManager.groupByDay([
            photo("a", "2026-12-26T10:00:00+07:00"),
            // Still 25 December in UTC, already 26 December in Jakarta.
            photo("b", "2026-12-26T00:30:00+07:00"),
            photo("c", "2026-12-25T23:30:00+07:00"),
            photo("d", "2025-12-25T10:00:00+07:00")
        ], calendar: calendar)
        XCTAssertEqual(groups.map { $0.photos.map(\.id) }, [["a", "b"], ["c"], ["d"]])
    }

    func testNotificationTitleRepeatingAppNameIsHidden() {
        func post(title: String) -> NotificationPostPayload {
            NotificationPostPayload(key: "k", packageName: "p", appName: "Facebook", title: title, text: "t", ts: 0, canReply: false)
        }
        XCTAssertEqual(post(title: "Facebook").distinctTitle, "")
        XCTAssertEqual(post(title: "Shenhe").distinctTitle, "Shenhe")
    }

    @MainActor
    func testPhotoStepsStopAtBothEnds() {
        let photos = ["a", "b", "c"].map {
            PhotoItem(id: $0, name: $0, mime: "image/jpeg", width: 1, height: 1, size: 1, ts: 0)
        }
        let manager = PhotoManager()
        manager.photos = photos
        XCTAssertNil(manager.photo(-1, from: photos[0]))
        XCTAssertEqual(manager.photo(1, from: photos[0])?.id, "b")
        XCTAssertEqual(manager.photo(-1, from: photos[2])?.id, "b")
        XCTAssertNil(manager.photo(1, from: photos[2]))
    }

    func testMediaHasTrackOnlyWithASong() {
        func state(active: Bool, playing: Bool, title: String) -> MediaStatePayload {
            MediaStatePayload(
                active: active, playing: playing, title: title, artist: "", album: "",
                appName: "", durationMs: 0, positionMs: 0, volume: 0, maxVolume: 15, artworkB64: nil
            )
        }
        XCTAssertFalse(state(active: true, playing: false, title: "").hasTrack)
        XCTAssertFalse(state(active: false, playing: false, title: "Old").hasTrack)
        XCTAssertTrue(state(active: true, playing: false, title: "Paused").hasTrack)
        XCTAssertTrue(state(active: true, playing: true, title: "").hasTrack)
    }

    func testMediaProgressAdvancesOnlyWhilePlaying() {
        func state(playing: Bool, position: Int64, duration: Int64) -> MediaStatePayload {
            MediaStatePayload(
                active: true, playing: playing, title: "Song", artist: "", album: "",
                appName: "", durationMs: duration, positionMs: position, volume: 0, maxVolume: 15, artworkB64: nil
            )
        }
        XCTAssertEqual(state(playing: true, position: 40_000, duration: 200_000).progress(after: 10), 0.25)
        XCTAssertEqual(state(playing: false, position: 40_000, duration: 200_000).progress(after: 10), 0.2)
        XCTAssertEqual(state(playing: true, position: 199_000, duration: 200_000).progress(after: 60), 1)
        XCTAssertNil(state(playing: true, position: 40_000, duration: 0).progress(after: 10))
        XCTAssertNil(state(playing: true, position: -1, duration: 200_000).progress(after: 10))
    }
}
