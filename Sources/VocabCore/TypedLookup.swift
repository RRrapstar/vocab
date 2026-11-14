import Foundation

/// What a typed 词典 query shows once its suggestions arrive.
///
/// A query with no local headword match (only 「你是不是要找」 spelling guesses, e.g. "mifare" →
/// mare, milage …) used to show the first guess, so 维基百科 / 百度百科 were asked about "mare"
/// and never about the word actually typed. Now the literal query is looked up first (online
/// sources included); the first guess is only shown when no online source finds the literal word.
public struct TypedLookupPlan: Equatable, Sendable {
    /// Word whose entries to show now.
    public var show: String
    /// Sidebar row to highlight (nil: none — the literal query isn't a row).
    public var select: Suggestion.ID?
    /// Spelling guess to fall back to when every online source misses `show`.
    public var fallback: Suggestion?

    public init(show: String, select: Suggestion.ID?, fallback: Suggestion?) {
        self.show = show; self.select = select; self.fallback = fallback
    }

    public static func make(query: String, suggestions: [Suggestion], hasNetworkSources: Bool) -> TypedLookupPlan {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // A local headword match (exact or prefix) wins, as before.
        if let m = suggestions.first(where: { $0.kind == .match }) {
            return TypedLookupPlan(show: m.word, select: m.id, fallback: nil)
        }
        guard let guess = suggestions.first(where: { $0.kind == .spelling }) else {
            return TypedLookupPlan(show: q, select: nil, fallback: nil)
        }
        // Only spelling guesses: nothing online to ask, so the best guess it is.
        guard hasNetworkSources else { return TypedLookupPlan(show: guess.word, select: guess.id, fallback: nil) }
        return TypedLookupPlan(show: q, select: nil, fallback: guess)
    }
}

/// Tracks the online answers for a literal query shown under a pending spelling fallback.
public struct NetworkFallbackWait: Equatable, Sendable {
    public enum Decision: Equatable, Sendable { case wait, keepLiteral, fallBack }
    public let term: String
    public private(set) var waiting: Set<String>
    public private(set) var foundAny = false

    /// `waiting`: ids of the online sources still to answer; `foundAlready`: a cached source already has it.
    public init(term: String, waiting: Set<String>, foundAlready: Bool = false) {
        self.term = term; self.waiting = waiting; self.foundAny = foundAlready
    }

    /// Decision with no further answers (e.g. everything came from the cache).
    public var decision: Decision { foundAny ? .keepLiteral : waiting.isEmpty ? .fallBack : .wait }

    /// One online source answered for `term`: `found` when it has an article (a failure counts as a miss).
    public mutating func answer(_ source: String, term t: String, found: Bool) -> Decision {
        guard t == term else { return .wait }
        waiting.remove(source)
        if found { foundAny = true }
        return decision
    }
}
