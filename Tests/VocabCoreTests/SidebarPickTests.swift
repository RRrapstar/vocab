import XCTest
@testable import VocabCore

/// The real 「最近查询」 click chain: List selection → SidebarPick.route → gate.openFromHistory,
/// field left empty → search-field end-editing sync → finished lookup paints → dwell.
final class SidebarPickTests: XCTestCase {
    private func seeded() -> (LookupHistoryGate, Date) {
        var gate = LookupHistoryGate(history: LookupHistory(limit: 20))
        let t0 = Date(timeIntervalSince1970: 1_761_500_000)
        for (i, w) in ["itinerary", "adjacent", "赍", "Trie", "proof"].enumerated() {
            gate.recordActiveLookup(w, at: t0 + Double(i))
        }
        return (gate, t0)
    }

    func testClickRecentShowsResultWithoutTouchingHistory() {
        var (gate, _) = seeded()
        let before = gate.history
        var query = ""               // recents are only listed under an empty field
        var searchedTerm = ""        // right pane on 每日词汇

        // 1) List selection set → pick.
        let pick = SidebarPick.route(.recent("itinerary"))
        XCTAssertEqual(pick, .browseHistory("itinerary"))
        guard case .browseHistory(let w) = pick else { return XCTFail() }
        gate.openFromHistory(w)
        query = SidebarPick.queryAfterBrowse(current: query)
        XCTAssertEqual(query, "", "browse must not fill the search field")

        // 2) Clicking the list ends editing in the search field: its action syncs "" → no-op.
        XCTAssertFalse(LookupHistoryGate.shouldApplySearchFieldText(currentQuery: query, fieldText: ""))

        // 3) The lookup finishes: it must paint even though the field is empty (the 587c6e7 bug:
        //    the field sync emptied `query` and the empty-field guard dropped the result).
        XCTAssertTrue(SidebarPick.mayShowResult(query: query, browsing: true))
        searchedTerm = w
        XCTAssertEqual(searchedTerm, "itinerary")

        // 4) Sidebar still lists 最近查询 in the same order, row stays highlighted.
        XCTAssertEqual(SidebarContent.make(query: query, suggestionsFor: nil, words: [], recents: gate.history.words),
                       .recents(before.words))
        XCTAssertEqual(SidebarPick.keepSelection(.recent("itinerary"), searchedTerm: searchedTerm), .recent("itinerary"))

        // 5) Dwell can't record; history (order and times) unchanged.
        XCTAssertFalse(gate.commitDwell(searchedTerm))
        XCTAssertEqual(gate.history, before)
    }

    func testTypedLookupUnderEmptyFieldStillDropped() {
        XCTAssertFalse(SidebarPick.mayShowResult(query: "  ", browsing: false))
        XCTAssertTrue(SidebarPick.mayShowResult(query: "word", browsing: false))
    }

    func testSameRowClickableAgainOnceEntryGone() {
        // Field cleared / another word shown: the highlight drops so the same row re-fires.
        XCTAssertNil(SidebarPick.keepSelection(.recent("itinerary"), searchedTerm: ""))
        XCTAssertNil(SidebarPick.keepSelection(.recent("itinerary"), searchedTerm: "proof"))
        XCTAssertEqual(SidebarPick.keepSelection(.recent("Trie"), searchedTerm: "trie"), .recent("Trie"))
        XCTAssertEqual(SidebarPick.keepSelection(.suggestion("x"), searchedTerm: ""), .suggestion("x"))
    }

    func testRouteSuggestionAndNil() {
        XCTAssertEqual(SidebarPick.route(.suggestion("id1")), .selectSuggestion("id1"))
        XCTAssertEqual(SidebarPick.route(nil), .none)
    }
}
