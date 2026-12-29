import Foundation
import XCTest

final class PairingListTests: XCTestCase {
    private func phone(_ name: String?) -> PairingRecord {
        var record = PairingRecord.generateNew(macName: "Mac", relayUrl: "wss://relay.example.com/ws", relayToken: "tok")
        record.phoneName = name
        return record
    }

    /// "A" active, after "B" was added first.
    private func twoPhones() -> (PairingList, a: PairingRecord, b: PairingRecord) {
        let b = phone("B")
        var list = PairingList(active: b)
        list.selectNew()
        list.active.phoneName = "A"
        return (list, list.active, b)
    }

    func testReadsTheSingleRecordOfOlderVersions() throws {
        let record = phone("Pixel")
        let list = try JSONDecoder().decode(PairingList.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(list, PairingList(active: record))
    }

    func testStoredListKeepsAllPhonesAndOlderVersionsReadTheActiveOne() throws {
        let (list, a, _) = twoPhones()
        let data = try JSONEncoder().encode(list)
        XCTAssertEqual(try JSONDecoder().decode(PairingList.self, from: data), list)
        XCTAssertEqual(try JSONDecoder().decode(PairingRecord.self, from: data), a)
    }

    func testAddedPhoneGetsItsOwnKeyAndTheSameRelay() {
        let (list, a, b) = twoPhones()
        XCTAssertNotEqual(a.pairId, b.pairId)
        XCTAssertNotEqual(a.masterKeyB64Url, b.masterKeyB64Url)
        XCTAssertNotEqual(a.bleUuid, b.bleUuid)
        XCTAssertEqual(a.relayUrl, b.relayUrl)
        XCTAssertEqual(list.phones, [a, b])
    }

    func testSwitchingKeepsTheOrder() {
        var (list, a, b) = twoPhones()
        list.select(b.pairId)
        XCTAssertEqual(list.active, b)
        XCTAssertEqual(list.phones, [a, b])
        list.select("unknown")
        XCTAssertEqual(list.active, b)
    }

    func testLeavingWithoutAPhoneGoesBackAndReusesTheRecord() {
        var (list, a, b) = twoPhones()
        list.selectNew()
        let new = list.active
        XCTAssertNil(new.phoneName)
        XCTAssertEqual(list.phones, [a, b])
        list.leaveNew()
        XCTAssertEqual(list.active, a)
        list.selectNew()
        XCTAssertEqual(list.active, new)
        list.selectNew()
        XCTAssertEqual(list.active, new)
    }

    func testFirstPairingHasNothingToGoBackTo() {
        let new = phone(nil)
        var list = PairingList(active: new)
        list.selectNew()
        list.leaveNew()
        XCTAssertEqual(list, PairingList(active: new))
        XCTAssertTrue(list.phones.isEmpty)
    }

    func testRemoving() {
        var (list, a, b) = twoPhones()
        list.remove(b.pairId)
        XCTAssertEqual(list, PairingList(active: a))

        (list, a, b) = twoPhones()
        list.remove(a.pairId)
        XCTAssertEqual(list, PairingList(active: b))

        list.remove(b.pairId)
        XCTAssertNil(list.active.phoneName)
        XCTAssertNotEqual(list.active.masterKeyB64Url, b.masterKeyB64Url)
        XCTAssertTrue(list.others.isEmpty)
    }

    func testResetReplacesOnlyTheActiveKey() {
        var (list, a, b) = twoPhones()
        list.selectNew()
        list.leaveNew() // leaves an unused record behind
        list.resetActive()
        XCTAssertNil(list.active.phoneName)
        XCTAssertNotEqual(list.active.masterKeyB64Url, a.masterKeyB64Url)
        XCTAssertEqual(list.others, [b])
    }

    func testRelayAppliesToEveryPhone() {
        var (list, _, _) = twoPhones()
        list.setRelay(url: nil, token: nil)
        XCTAssertTrue(([list.active] + list.others).allSatisfy { $0.relayUrl == nil && $0.relayToken == nil })
    }
}
