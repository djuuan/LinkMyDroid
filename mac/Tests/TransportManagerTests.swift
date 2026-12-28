import Foundation
import Network
import XCTest

/// Speaks just enough of the phone side to connect over loopback and, optionally, answer pings.
private final class FakePhone: @unchecked Sendable {
    private let queue = DispatchQueue(label: "fake-phone")
    private let conn: NWConnection
    private let keys: LMDDerivedKeys
    private let answers: Bool
    private var deframer = LMDStreamDeframer()
    private var seq: UInt64 = 0
    let closed = XCTestExpectation(description: "Mac closed the connection")

    init(port: UInt16, keys: LMDDerivedKeys, answers: Bool) {
        conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        self.keys = keys
        self.answers = answers
        conn.start(queue: queue)
        read()
    }

    func close() { conn.cancel() }

    private func read() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            for body in (try? self.deframer.append(data ?? Data())) ?? [] {
                guard self.answers,
                      let frame = try? LMDCodec.decodeFrameBody(body, keys: self.keys, expectedDirection: .macToPhone),
                      frame.frameType == .ping else { continue }
                self.seq += 1
                let pong = try? LMDCodec.encodeFrame(
                    keys: self.keys, direction: .phoneToMac, frameType: .pong,
                    epoch: 7, seq: self.seq, plaintext: Data("{\"ts\":1}".utf8)
                )
                self.conn.send(content: pong, completion: .contentProcessed { _ in })
            }
            if isComplete || error != nil { self.closed.fulfill() } else { self.read() }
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
}
