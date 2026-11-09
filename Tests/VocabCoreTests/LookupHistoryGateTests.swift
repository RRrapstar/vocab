import XCTest
@testable import VocabCore

final class LookupHistoryGateTests: XCTestCase {
    /// Same public entry the sidebar uses (`openFromHistory`), then the search-field mirror + dwell
    /// sequence that used to rewrite history after 9378f40.
    func testOpenFromHistoryThenSearchFieldMirrorAndDwellDoesNotReorder() {
        var gate = LookupHistoryGate(history: LookupHistory(limit: 20))
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        gate.recordActiveLookup("serendipity", at: t0)
        gate.recordActiveLookup("adjust", at: t0 + 10)
        gate.recordActiveLookup("朝三暮四", at: t0 + 20)
        XCTAssertEqual(gate.history.words, ["朝三暮四", "adjust", "serendipity"])
        let before = gate.history

        // 1) Sidebar click entry (Views.pick → openFromHistory).
        gate.openFromHistory("serendipity")
        XCTAssertTrue(gate.suppressRecord)
        XCTAssertEqual(gate.history, before, "openFromHistory must not write")

        // 2) Toolbar mirrors stringValue → controlTextDidChange with the same text (no-op).
        XCTAssertFalse(LookupHistoryGate.shouldApplySearchFieldText(currentQuery: "serendipity", fieldText: "serendipity"))
        // If a buggy path applied it anyway, noteUserEditedQuery would clear suppress — we do not.

        // 3) queryChanged dwell after ~1.2s.
        XCTAssertFalse(gate.commitDwell("serendipity", at: t0 + 100))
        XCTAssertEqual(gate.history.words, ["朝三暮四", "adjust", "serendipity"])
        XCTAssertEqual(gate.history.entries.first { $0.word == "serendipity" }?.date, t0)
        XCTAssertEqual(gate.history, before)
    }

    func testActiveLookupStillRecordsAndReorders() {
        var gate = LookupHistoryGate(history: LookupHistory(limit: 20))
        let t0 = Date(timeIntervalSince1970: 1_700_000_100)
        gate.recordActiveLookup("alpha", at: t0)
        gate.recordActiveLookup("beta", at: t0 + 1)
        gate.openFromHistory("alpha")
        // User types / pastes a new query → clears suppress and records.
        gate.noteUserEditedQuery()
        gate.recordActiveLookup("gamma", at: t0 + 2)
        XCTAssertEqual(gate.history.words, ["gamma", "beta", "alpha"])
        XCTAssertFalse(gate.suppressRecord)
        // Dwell after real typing also records.
        XCTAssertTrue(gate.commitDwell("gamma", at: t0 + 3))
        XCTAssertEqual(gate.history.entries.first?.date, t0 + 3)
    }

    func testSearchFieldSyncDetectsRealEdit() {
        XCTAssertTrue(LookupHistoryGate.shouldApplySearchFieldText(currentQuery: "old", fieldText: "new"))
        XCTAssertFalse(LookupHistoryGate.shouldApplySearchFieldText(currentQuery: "same", fieldText: "same"))
    }

    func testNavigationBrowseAlsoSuppressesDwell() {
        var gate = LookupHistoryGate()
        let t0 = Date(timeIntervalSince1970: 50)
        gate.recordActiveLookup("one", at: t0)
        gate.recordActiveLookup("two", at: t0 + 1)
        let before = gate.history
        gate.openFromNavigation("one")
        XCTAssertFalse(gate.commitDwell("one", at: t0 + 9))
        XCTAssertEqual(gate.history, before)
    }
}
