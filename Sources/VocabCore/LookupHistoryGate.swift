import Foundation

/// Decides when 「最近查询」 may be rewritten. UI and tests share these entry points.
///
/// Real click path that previously reordered history:
/// `Views.pick(.recent)` → `open` (fill query) → toolbar mirrors `stringValue` →
/// `controlTextDidChange` assigns `query` again → `onChange` → `queryChanged` → dwell → `record`.
public struct LookupHistoryGate: Equatable, Sendable {
    public private(set) var history: LookupHistory
    /// After `openFromHistory`, dwell must not record until the user types or pastes.
    public private(set) var suppressRecord: Bool

    public init(history: LookupHistory = .init(), suppressRecord: Bool = false) {
        self.history = history
        self.suppressRecord = suppressRecord
    }

    /// Sidebar 「最近查询」 click: show the entry only — no new time, no reorder.
    public mutating func openFromHistory(_ word: String) {
        _ = word
        suppressRecord = true
    }

    /// Back / forward navigation: same as browsing history.
    public mutating func openFromNavigation(_ word: String) {
        openFromHistory(word)
    }

    /// Active lookup (paste, committed type-to-search, suggestion open with record).
    public mutating func recordActiveLookup(_ word: String, at date: Date = Date()) {
        suppressRecord = false
        history.record(word, at: date)
    }

    /// User really edited the search field (not a programmatic mirror of `open`).
    public mutating func noteUserEditedQuery() {
        suppressRecord = false
    }

    /// Debounced dwell after typing. Returns whether a write happened.
    @discardableResult
    public mutating func commitDwell(_ word: String, at date: Date = Date()) -> Bool {
        guard !suppressRecord else { return false }
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return false }
        history.record(w, at: date)
        return true
    }

    /// Search-field → model sync: skip when text already matches (programmatic `stringValue` mirror).
    public static func shouldApplySearchFieldText(currentQuery: String, fieldText: String) -> Bool {
        currentQuery != fieldText
    }
}
