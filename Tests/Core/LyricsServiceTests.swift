import XCTest
@testable import Cadence

private actor CountingProvider: RemoteLyricsProvider {
    var count = 0
    let record: RemoteLyricsRecord?
    let fail: Bool
    let delay: Duration
    init(_ record: RemoteLyricsRecord?, fail: Bool = false, delay: Duration = .milliseconds(20)) {
        self.record = record
        self.fail = fail
        self.delay = delay
    }
    func fetch(_ query: RecordingQuery) async throws -> ProviderLyricsResult {
        count += 1
        try await Task.sleep(for: delay)
        if fail { throw URLError(.notConnectedToInternet) }
        return ProviderLyricsResult(record: record)
    }
}

private final class FixtureURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let response: HTTPURLResponse
        var body = Data()
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if fields.contains(where: { $0.value == "Throttle" }) {
            response = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "40"])!
        } else if request.value(forHTTPHeaderField: "User-Agent")?.contains("Cadence/") != true {
            response = HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil)!
        } else if url.path.hasSuffix("/get") {
            response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
        } else {
            response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            body = Data("""
                [
                  {"trackName":"Moon","artistName":"Glow","albumName":"Alternate","duration":null,
                   "instrumental":false,"plainLyrics":"Incorrect recording"},
                  {"trackName":"Moon","artistName":"Glow","albumName":"Disk","duration":60,
                   "instrumental":false,"syncedLyrics":"[00:01.00]blue flame"}
                ]
                """.utf8)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor final class LyricsServiceTests: XCTestCase {
    private var db: URL { FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite") }
    private func record(title: String = "Møon", artist: String = "Glōw", duration: Double = 60) -> RemoteLyricsRecord {
        RemoteLyricsRecord(trackName: title, artistName: artist, albumName: "Disk", duration: duration,
                           instrumental: false, hasWordSync: false, lyricsfile: "malformed", syncedLyrics: "[00:01.00]Blue fire", plainLyrics: nil)
    }

    func testMetadataVariantsRespectDurationArtistAndLiveRecording() {
        let query = RecordingQuery(title: "Møon (2024 Remaster)", artist: "Glōw feat. Halo", album: "Disk", duration: 61)
        XCTAssertNotNil(query.score(record()))
        XCTAssertNil(query.score(record(title: "Møon (Live)")))
        XCTAssertNil(query.score(record(artist: "Other artist")))
        XCTAssertNil(query.score(record(duration: 66)))
        let live = RecordingQuery(title: "Dance – Live", artist: "One", album: "", duration: 60)
        XCTAssertNil(live.score(record(title: "Dance", artist: "One")))
    }

    func testConcurrentLookupCoalescesAndReestimatesCachedRawResponse() async throws {
        let database = db
        defer { try? FileManager.default.removeItem(at: database) }
        let provider = CountingProvider(record())
        let service = LyricsService(provider: provider, storeURL: database)
        async let first = service.lookup(title: "Møon", artist: "Glōw", album: "Disk", duration: 60)
        async let second = service.lookup(title: "Møon", artist: "Glōw", album: "Disk", duration: 60, estimate: false)
        let values = try await (first, second)
        XCTAssertEqual(values.0?.quality, .estimated)
        XCTAssertEqual(values.1?.quality, .line)
        let count = await provider.count
        XCTAssertEqual(count, 1)
    }

    func testImportAndNegativeLookupPersistAcrossInstances() async throws {
        let database = db
        defer { try? FileManager.default.removeItem(at: database) }
        let first = LyricsService(provider: CountingProvider(nil), storeURL: database)
        try await first.storeImport("[00:01.00]<00:01.00>灯", format: "lrc", trackID: "my-file")
        let missing = try await first.lookup(title: "New", artist: "Glow", album: "", duration: 6)
        XCTAssertNil(missing)
        let provider = CountingProvider(nil)
        let second = LyricsService(provider: provider, storeURL: database)
        let existing = try await second.imported(trackID: "my-file", duration: 6)
        XCTAssertEqual(existing?.words.first?.text, "灯")
        let again = try await second.lookup(title: "New", artist: "Glow", album: "", duration: 6)
        XCTAssertNil(again)
        let count = await provider.count
        XCTAssertEqual(count, 0)
    }

    func testOrdinaryLookupJoinsExplicitRetryWhileAnEarlierMissIsCached() async throws {
        let database = db
        defer { try? FileManager.default.removeItem(at: database) }
        let first = LyricsService(provider: CountingProvider(nil), storeURL: database)
        let missing = try await first.lookup(title: "Møon", artist: "Glōw", album: "Disk", duration: 60)
        XCTAssertNil(missing)

        let provider = CountingProvider(record(), delay: .milliseconds(180))
        let service = LyricsService(provider: provider, storeURL: database)
        async let retried = service.lookup(title: "Møon", artist: "Glōw", album: "Disk", duration: 60, retryMissing: true)
        for _ in 0..<200 {
            if await provider.count > 0 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        let ordinary = try await service.lookup(title: "Møon", artist: "Glōw", album: "Disk", duration: 60)
        let explicit = try await retried
        XCTAssertEqual(ordinary?.lines.first?.text, "Blue fire")
        XCTAssertEqual(explicit?.lines.first?.text, ordinary?.lines.first?.text)
        let count = await provider.count
        XCTAssertEqual(count, 1)
    }

    func testTransportErrorsAreNotNegativeCached() async throws {
        let database = db
        defer { try? FileManager.default.removeItem(at: database) }
        let provider = CountingProvider(nil, fail: true)
        let service = LyricsService(provider: provider, storeURL: database)
        for _ in 0..<2 {
            do {
                _ = try await service.lookup(title: "New", artist: "Glow", album: "", duration: 6)
                XCTFail("Offline failures must reach diagnostics")
            } catch let error as URLError { XCTAssertEqual(error.code, .notConnectedToInternet) }
        }
        let count = await provider.count
        XCTAssertEqual(count, 2)
    }

    func testLRCLIBExactMissSearchSkipsNullDurationRowAndSendsIdentification() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureURLProtocol.self]
        let provider = LRCLIBProvider(session: URLSession(configuration: config))
        let result = try await provider.fetch(RecordingQuery(title: "Moon", artist: "Glow", album: "Disk", duration: 60))
        XCTAssertEqual(result.record?.trackName, "Moon")
        XCTAssertEqual(result.record?.albumName, "Disk")
        XCTAssertEqual(result.record?.syncedLyrics, "[00:01.00]blue flame")
    }

    func testServerRetryAfterPersistsAcrossRequests() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureURLProtocol.self]
        let provider = LRCLIBProvider(session: URLSession(configuration: config))
        for title in ["Throttle", "Moon"] {
            do {
                _ = try await provider.fetch(RecordingQuery(title: title, artist: "Glow", album: "Disk", duration: 60))
                XCTFail("A subsequent request must respect the server's cooldown")
            } catch RemoteLyricsError.rateLimited(let delay) { XCTAssertGreaterThanOrEqual(delay, 39) }
        }
    }
}
