import Foundation
import Network
import XCTest

/// Speaks just enough of the phone side to connect over loopback: a ping first, then optionally answers to pings.
private final class FakePhone: @unchecked Sendable {
    private let queue = DispatchQueue(label: "fake-phone")
    private let conn: NWConnection
    private let keys: LMDDerivedKeys
    private let answers: Bool
    private var deframer = LMDStreamDeframer()
    private var seq: UInt64 = 0
    let closed = XCTestExpectation(description: "Mac closed the connection")
    private(set) var isClosed = false

    init(port: UInt16, keys: LMDDerivedKeys, answers: Bool) {
        conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        self.keys = keys
        self.answers = answers
        conn.start(queue: queue)
        queue.async { self.send(.ping) }
        read()
    }

    func close() { conn.cancel() }

    private func send(_ type: LMDFrameType) {
        seq += 1
        let wire = try? LMDCodec.encodeFrame(
            keys: keys, direction: .phoneToMac, frameType: type,
            epoch: 7, seq: seq, plaintext: Data("{\"ts\":1}".utf8)
        )
        conn.send(content: wire, completion: .contentProcessed { _ in })
    }

    private func read() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            for body in (try? self.deframer.append(data ?? Data())) ?? [] {
                guard self.answers,
                      let frame = try? LMDCodec.decodeFrameBody(body, keys: self.keys, expectedDirection: .macToPhone),
                      frame.frameType == .ping else { continue }
                self.send(.pong)
            }
            if isComplete || error != nil {
                self.isClosed = true
                self.closed.fulfill()
            } else {
                self.read()
            }
        }
    }
}

final class TransportManagerTests: XCTestCase {
    private func waitForRoute(_ route: LinkRoute, _ transport: TransportManager, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if transport.currentRoute == route { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    /// The phone retries until the listener is up, as the real app does.
    private func connect(_ transport: TransportManager, port: UInt16, keys: LMDDerivedKeys, answers: Bool) async -> FakePhone? {
        for _ in 0..<12 {
            let phone = FakePhone(port: port, keys: keys, answers: answers)
            if await waitForRoute(.lan, transport, timeout: 0.4) { return phone }
            phone.close()
        }
        return nil
    }

    func testListenerComesBackAfterRestart() async throws {
        let port: UInt16 = 47991
        let pairing = PairingRecord.generateNew(macName: "Test", relayUrl: nil, relayToken: nil)
        let keys = try pairing.derivedKeys()
        let transport = TransportManager(port: port)
        defer { transport.stop() }
        transport.start(with: pairing)
        let first = await connect(transport, port: port, keys: keys, answers: true)
        XCTAssertNotNil(first)

        transport.start(with: pairing)
        await fulfillment(of: [try XCTUnwrap(first).closed], timeout: 2)
        let second = await connect(transport, port: port, keys: keys, answers: true)
        XCTAssertNotNil(second, "Phone could not reconnect after a transport restart")
    }

    func testVerifyLinkKeepsAnsweringPhoneConnected() async throws {
        let port: UInt16 = 47992
        let pairing = PairingRecord.generateNew(macName: "Test", relayUrl: nil, relayToken: nil)
        let transport = TransportManager(port: port)
        defer { transport.stop() }
        transport.start(with: pairing)
        let connected = await connect(transport, port: port, keys: try pairing.derivedKeys(), answers: true)
        let phone = try XCTUnwrap(connected)

        phone.closed.isInverted = true
        transport.verifyLink()
        await fulfillment(of: [phone.closed], timeout: 3.5)
        XCTAssertEqual(transport.currentRoute, .lan)
    }

    func testVerifyLinkRebuildsWhenPhoneIsSilent() async throws {
        let port: UInt16 = 47993
        let pairing = PairingRecord.generateNew(macName: "Test", relayUrl: nil, relayToken: nil)
        let keys = try pairing.derivedKeys()
        let transport = TransportManager(port: port)
        defer { transport.stop() }
        transport.start(with: pairing)
        let connected = await connect(transport, port: port, keys: keys, answers: false)
        let silent = try XCTUnwrap(connected)

        transport.verifyLink()
        await fulfillment(of: [silent.closed], timeout: 5)
        let back = await connect(transport, port: port, keys: keys, answers: true)
        XCTAssertNotNil(back)
    }

    func testOnlyTheActivePhoneGetsTheLink() async throws {
        let port: UInt16 = 47994
        let first = PairingRecord.generateNew(macName: "Test"), second = PairingRecord.generateNew(macName: "Test")
        let transport = TransportManager(port: port)
        defer { transport.stop() }
        transport.start(with: first)
        let connected = await connect(transport, port: port, keys: try first.derivedKeys(), answers: true)
        let active = try XCTUnwrap(connected)

        // Another paired phone keeps trying. It is refused, and the active one doesn't notice.
        let other = FakePhone(port: port, keys: try second.derivedKeys(), answers: true)
        await fulfillment(of: [other.closed], timeout: 2)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(active.isClosed)
        XCTAssertEqual(transport.currentRoute, .lan)

        transport.start(with: second)
        await fulfillment(of: [active.closed], timeout: 2)
        let switched = await connect(transport, port: port, keys: try second.derivedKeys(), answers: true)
        XCTAssertNotNil(switched, "The other phone could not connect after the switch")
    }

    func testSamePhoneCanReplaceItsOwnConnection() async throws {
        let port: UInt16 = 47995
        let pairing = PairingRecord.generateNew(macName: "Test")
        let keys = try pairing.derivedKeys()
        let transport = TransportManager(port: port)
        defer { transport.stop() }
        transport.start(with: pairing)
        let connected = await connect(transport, port: port, keys: keys, answers: true)
        let old = try XCTUnwrap(connected)

        let new = FakePhone(port: port, keys: keys, answers: true)
        await fulfillment(of: [old.closed], timeout: 2)
        new.closed.isInverted = true
        await fulfillment(of: [new.closed], timeout: 0.5)
        XCTAssertEqual(transport.currentRoute, .lan)
    }

    func testSilentConnectionIsClosed() async throws {
        let port: UInt16 = 47996
        let transport = TransportManager(port: port)
        defer { transport.stop() }
        transport.start(with: PairingRecord.generateNew(macName: "Test"))
        try await Task.sleep(for: .milliseconds(500))
        let conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        let closed = XCTestExpectation(description: "Mac closed the connection")
        conn.start(queue: .global())
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in closed.fulfill() }
        await fulfillment(of: [closed], timeout: 7)
        XCTAssertEqual(transport.currentRoute, .disconnected)
    }
}
