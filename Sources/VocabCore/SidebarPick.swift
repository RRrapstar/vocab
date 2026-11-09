import Foundation

/// 词典 sidebar rows: suggestions while typing, recent lookups otherwise.
public enum SidebarItem: Hashable, Sendable {
    case suggestion(String)   // Suggestion.ID
    case recent(String)
}

/// What a sidebar selection does. Shared by `MainView.pick` and the tests, so the real click
/// chain (List selection → pick → model) is the one under test.
public enum SidebarPick: Equatable, Sendable {
    /// Show a suggestion of the current query (the field keeps the typed text).
    case selectSuggestion(String)
    /// 「最近查询」 row: show that word's entry and nothing else. The search field stays as it
    /// is (empty — recents are only listed under an empty field), so the sidebar keeps showing
    /// 「最近查询」 in the same order, and no history time changes.
    case browseHistory(String)
    case none

    public static func route(_ item: SidebarItem?) -> SidebarPick {
        switch item {
        case .suggestion(let id)?: return .selectSuggestion(id)
        case .recent(let w)?: return .browseHistory(w)
        case nil: return .none
        }
    }

    /// A history browse never writes the search field: the query after the click is the query
    /// before it. (Filling the field used to swap the sidebar from 「最近查询」 to 无建议/suggestions
    /// and, before 587c6e7, re-ran a typed lookup that rewrote history.)
    public static func queryAfterBrowse(current: String) -> String { current }

    /// Whether a finished lookup may paint its entry. Normally not under an empty field (it was
    /// cleared meanwhile), but a history browse deliberately shows under the empty field.
    public static func mayShowResult(query: String, browsing: Bool) -> Bool {
        browsing || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Keep a 「最近查询」 highlight only while that word is on screen, so clicking the same row
    /// again after the entry went away (field cleared, other word) fires a new selection.
    public static func keepSelection(_ sel: SidebarItem?, searchedTerm: String) -> SidebarItem? {
        if case .recent(let w)? = sel, w.caseInsensitiveCompare(searchedTerm) != .orderedSame { return nil }
        return sel
    }
}
