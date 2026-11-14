import XCTest
@testable import VocabCore

/// "mifare": no local headword, only spelling guesses (mare, mare's nest, milage …). The literal
/// query must reach 维基百科 / 百度百科; the guess is only a fallback.
final class TypedLookupTests: XCTestCase {
    private let guesses = ["mare", "mare's nest", "milage", "minaret"].map { Suggestion(word: $0, kind: .spelling) }

    func testSpellingOnlyLooksUpLiteralQueryOnline() {
        let p = TypedLookupPlan.make(query: " mifare ", suggestions: guesses, hasNetworkSources: true)
        XCTAssertEqual(p.show, "mifare", "online sources must be asked about the typed word, not \"mare\"")
        XCTAssertNil(p.select, "no 你是不是要找 row is highlighted while the literal word shows")
        XCTAssertEqual(p.fallback?.word, "mare")
    }

    func testSpellingOnlyWithoutNetworkShowsBestGuess() {
        let p = TypedLookupPlan.make(query: "mifare", suggestions: guesses, hasNetworkSources: false)
        XCTAssertEqual(p.show, "mare")
        XCTAssertEqual(p.select, guesses[0].id)
        XCTAssertNil(p.fallback)
    }

    func testLocalMatchStillWins() {
        let s = [Suggestion(word: "mare", kind: .match), Suggestion(word: "mares", kind: .match)] + guesses
        let p = TypedLookupPlan.make(query: "mare", suggestions: s, hasNetworkSources: true)
        XCTAssertEqual(p.show, "mare"); XCTAssertEqual(p.select, s[0].id); XCTAssertNil(p.fallback)
    }

    func testNoSuggestionsShowsLiteral() {
        let p = TypedLookupPlan.make(query: "zxqv", suggestions: [], hasNetworkSources: true)
        XCTAssertEqual(p, TypedLookupPlan(show: "zxqv", select: nil, fallback: nil))
    }

    func testFallbackWaitKeepsLiteralWhenAnySourceFinds() {
        var w = NetworkFallbackWait(term: "mifare", waiting: ["baike", "wiki"])
        XCTAssertEqual(w.decision, .wait)
        XCTAssertEqual(w.answer("baike", term: "mifare", found: false), .wait)
        XCTAssertEqual(w.answer("wiki", term: "mifare", found: true), .keepLiteral)
    }

    func testFallbackWaitFallsBackWhenAllMissOrFail() {
        var w = NetworkFallbackWait(term: "mifare", waiting: ["baike", "wiki"])
        XCTAssertEqual(w.answer("wiki", term: "other", found: true), .wait, "answers for another term are ignored")
        XCTAssertEqual(w.answer("wiki", term: "mifare", found: false), .wait)
        XCTAssertEqual(w.answer("baike", term: "mifare", found: false), .fallBack)
    }

    func testFallbackWaitFromCache() {
        XCTAssertEqual(NetworkFallbackWait(term: "x", waiting: [], foundAlready: true).decision, .keepLiteral)
        XCTAssertEqual(NetworkFallbackWait(term: "x", waiting: []).decision, .fallBack)
    }
}

/// Serves canned Wikipedia API answers; records every requested URL.
final class MockWikiProtocol: URLProtocol {
    nonisolated(unsafe) static var requests: [URL] = []
    nonisolated(unsafe) static var handler: (URL) -> (Int, String) = { _ in (404, "{}") }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        Self.requests.append(url)
        let (code, body) = Self.handler(url)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class WikipediaLiteralLookupTests: XCTestCase {
    private var saved: URLSession!
    override func setUp() {
        saved = WikipediaClient.session
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [MockWikiProtocol.self]
        WikipediaClient.session = URLSession(configuration: c)
        MockWikiProtocol.requests = []
    }
    override func tearDown() { WikipediaClient.session = saved }

    /// Lower-case "mifare": zh has no page; en normalizes mifare → Mifare and redirects to MIFARE.
    func testLowercaseQueryFollowsNormalizationAndRedirect() async {
        MockWikiProtocol.handler = { url in
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let titles = q.first { $0.name == "titles" }?.value
            switch (url.host, url.path, titles) {
            case ("zh.wikipedia.org", "/w/api.php", "mifare"?):
                return (200, #"{"query":{"normalized":[{"from":"mifare","to":"Mifare"}],"pages":[{"ns":0,"title":"Mifare","missing":true}]}}"#)
            case ("en.wikipedia.org", "/w/api.php", "mifare"?):
                return (200, #"{"query":{"normalized":[{"from":"mifare","to":"Mifare"}],"redirects":[{"from":"Mifare","to":"MIFARE"}],"pages":[{"pageid":983754,"ns":0,"title":"MIFARE","langlinks":[{"lang":"de","title":"Mifare"}]}]}}"#)
            case ("en.wikipedia.org", "/api/rest_v1/page/summary/MIFARE", _):
                return (200, #"{"title":"MIFARE","description":"Contactless smart card technology","extract":"MIFARE is a series of integrated circuit chips used in contactless smart cards and proximity cards."}"#)
            default:
                return (404, "{}")
            }
        }
        let o = await WikipediaClient.fetch("mifare", languages: ["zh", "en"])
        guard case .found(let a) = o else { return XCTFail("MIFARE not found: \(o)") }
        XCTAssertEqual(a.title, "MIFARE")
        XCTAssertEqual(a.lang, "en")
        XCTAssertTrue(a.text.contains("contactless"))
        XCTAssertFalse(MockWikiProtocol.requests.contains { $0.absoluteString.lowercased().contains("=mare") || $0.path.hasSuffix("/mare") })
    }
}
