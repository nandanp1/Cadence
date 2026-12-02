import Foundation
import CryptoKit

struct RecordingQuery: Sendable {
    var title: String
    var artist: String
    var album: String
    var duration: Double

    private static let locale = Locale(identifier: "en_US_POSIX")

    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func strip(_ text: String, _ pattern: String) -> String {
        text.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var baseTitle: String {
        let noFeaturing = Self.strip(title, #"\s*[(\[]?\b(?:feat\.?|ft\.|featuring)\s+[^)\]]+[)\]]?\s*$"#)
        return Self.strip(noFeaturing, #"\s*(?:[-–—(\[])\s*(?:(?:19|20)\d\d\s+)?remaster(?:ed)?(?:\s+(?:version|(?:19|20)\d\d))*\s*[)\]]?\s*$"#)
    }
    var mainArtist: String {
        Self.strip(artist, #"\s*(?:[(\[]?\b(?:feat\.?|ft\.|featuring)\s+|;\s*).*$"#)
    }
    var cacheKey: String {
        let components = [title, artist, album].map(Self.normalized) + [String(duration.isFinite ? duration.rounded() : 0)]
        return SHA256.hash(data: Data(components.joined(separator: "\u{1F}").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func score(_ record: RemoteLyricsRecord) -> Double? {
        let candidateDuration = record.duration ?? 0
        let candidate = RecordingQuery(title: record.trackName, artist: record.artistName, album: record.albumName, duration: candidateDuration)
        guard !Self.normalized(baseTitle).isEmpty,
              Self.normalized(baseTitle) == Self.normalized(candidate.baseTitle),
              Self.normalized(mainArtist) == Self.normalized(candidate.mainArtist) else { return nil }
        let venueTokens = Set(["live", "concert", "unplugged"])
        if !album.isEmpty && !record.albumName.isEmpty {
            let firstAlbum = Set(Self.normalized(album).split(separator: " ").map(String.init))
            let secondAlbum = Set(Self.normalized(record.albumName).split(separator: " ").map(String.init))
            if firstAlbum.isDisjoint(with: venueTokens) != secondAlbum.isDisjoint(with: venueTokens) { return nil }
        }
        let distance = abs(duration - candidateDuration)
        guard duration <= 0 || (candidateDuration > 0 && distance <= 2) else { return nil }
        var value = 20.0
        if Self.normalized(album) == Self.normalized(record.albumName) { value += 9 }
        if Self.normalized(title) == Self.normalized(record.trackName) { value += 5 }
        if Self.normalized(artist) == Self.normalized(record.artistName) { value += 3 }
        value += record.hasWordSync == true ? 0.25 : 0
        return value - (duration > 0 ? distance : 0)
    }
}

struct RemoteLyricsRecord: Decodable, Sendable {
    let trackName: String
    let artistName: String
    let albumName: String
    let duration: Double?
    let instrumental: Bool
    let hasWordSync: Bool?
    let lyricsfile: String?
    let syncedLyrics: String?
    let plainLyrics: String?

    func document(duration: Double, estimate: Bool) throws -> LyricDocument? {
        if instrumental { return LyricDocument(lines: [], quality: .instrumental) }
        var failure: (any Error)?
        for (body, format) in [(lyricsfile, "yaml"), (syncedLyrics, "lrc"), (plainLyrics, "txt")] {
            guard let body, !body.isEmpty else { continue }
            do { return try LyricsParser.parse(body, format: format, duration: duration, estimate: estimate) }
            catch { failure = error }
        }
        if let failure { throw failure }
        return nil
    }
}

struct ProviderLyricsResult: Sendable {
    var record: RemoteLyricsRecord?
    var cacheable = true
}

protocol RemoteLyricsProvider: Sendable {
    func fetch(_ query: RecordingQuery) async throws -> ProviderLyricsResult
}

enum RemoteLyricsError: LocalizedError {
    case response, http(Int), rateLimited(Double), metadata

    var errorDescription: String? {
        switch self {
        case .response: "LRCLIB returned an unreadable response."
        case .http(let status): "LRCLIB returned HTTP \(status)."
        case .rateLimited(let seconds): "LRCLIB asked Cadence to wait \(Int(min(86400, max(1, seconds)).rounded(.up))) seconds."
        case .metadata: "A track title and artist are needed to look up lyrics."
        }
    }
}

actor LRCLIBProvider: RemoteLyricsProvider {
    private let session: URLSession
    private var inUse = false
    private var queue: [CheckedContinuation<Void, Never>] = []
    private var allowAfter = ContinuousClock.now
    private var blockedUntil = ContinuousClock.now

    init(session: URLSession? = nil) {
        if let session { self.session = session; return }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    func fetch(_ query: RecordingQuery) async throws -> ProviderLyricsResult {
        guard !query.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !query.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RemoteLyricsError.metadata }
        var fields = ["track_name": query.title, "artist_name": query.artist]
        if !query.album.isEmpty { fields["album_name"] = query.album }
        if query.duration.isFinite && (1...3600).contains(query.duration) { fields["duration"] = String(Int(query.duration.rounded())) }
        let exact = try await request(endpoint: "get", fields: fields)
        let decoder = JSONDecoder()
        if let data = exact.data {
            let record = try decoder.decode(RemoteLyricsRecord.self, from: data)
            if query.score(record) != nil { return ProviderLyricsResult(record: record, cacheable: exact.cacheable) }
        }
        let search = try await request(endpoint: "search", fields: ["track_name": query.baseTitle, "artist_name": query.mainArtist])
        guard let data = search.data else { return ProviderLyricsResult(record: nil, cacheable: search.cacheable) }
        let records = try decoder.decode([RemoteLyricsRecord].self, from: data)
        let best = records.compactMap { record in query.score(record).map { (record: record, score: $0) } }.max { $0.score < $1.score }
        return ProviderLyricsResult(record: best?.record, cacheable: search.cacheable)
    }

    private func acquire() async {
        if !inUse { inUse = true; return }
        await withCheckedContinuation { queue.append($0) }
    }

    private func release() {
        if queue.isEmpty { inUse = false } else { queue.removeFirst().resume() }
    }

    private func request(endpoint: String, fields: [String: String]) async throws -> (data: Data?, cacheable: Bool) {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "lrclib.net"
        parts.path = "/api/\(endpoint)"
        parts.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { throw RemoteLyricsError.response }
        var request = URLRequest(url: url)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.0"
        request.setValue("Cadence/\(version) (https://github.com/nandanp1/Cadence)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        await acquire()
        defer { release() }
        for attempt in 0...2 {
            try Task.checkCancellation()
            let blocked = ContinuousClock.now.duration(to: blockedUntil)
            if blocked > .seconds(8) { throw RemoteLyricsError.rateLimited(Double(blocked.components.seconds + 1)) }
            try await ContinuousClock().sleep(until: max(blockedUntil, allowAfter))
            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await session.data(for: request)
            } catch let error as URLError where [.timedOut, .networkConnectionLost].contains(error.code) && attempt < 2 {
                allowAfter = .now.advanced(by: .seconds(Double(attempt + 1)))
                continue
            }
            allowAfter = .now.advanced(by: .milliseconds(750))
            guard let http = response as? HTTPURLResponse else { throw RemoteLyricsError.response }
            let cacheable = !(http.value(forHTTPHeaderField: "Cache-Control") ?? "").lowercased().contains("no-store")
            if http.statusCode == 404 { return (nil, cacheable) }
            if http.statusCode == 200 {
                guard data.count <= 8_388_608 else { throw RemoteLyricsError.response }
                return (data, cacheable)
            }
            if [429, 500, 502, 503, 504].contains(http.statusCode) {
                let wait = Self.retryDelay(http, attempt: attempt)
                blockedUntil = .now.advanced(by: .seconds(wait))
                if wait > 8 || (attempt == 2 && http.statusCode == 429) { throw RemoteLyricsError.rateLimited(wait) }
                if attempt < 2 { continue }
            }
            throw RemoteLyricsError.http(http.statusCode)
        }
        throw RemoteLyricsError.response
    }

    private static func retryDelay(_ response: HTTPURLResponse, attempt: Int) -> Double {
        var delay = pow(2, Double(attempt))
        if let header = response.value(forHTTPHeaderField: "Retry-After") {
            if let seconds = Double(header), seconds.isFinite {
                delay = max(0, seconds)
            } else {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
                if let date = formatter.date(from: header) { delay = max(0, date.timeIntervalSinceNow) }
            }
        }
        return min(delay, 315_360_000) + Double.random(in: 0.05...0.23)
    }
}

actor LyricsService {
    private let provider: any RemoteLyricsProvider
    private let store: LyricsStore?
    private var memory: [String: (record: RemoteLyricsRecord, expiry: Date)] = [:]
    private struct PendingRequest {
        let task: Task<RemoteLyricsRecord?, Error>
        var readers: Set<UUID>
    }
    private var pending: [String: PendingRequest] = [:]

    init(provider: any RemoteLyricsProvider = LRCLIBProvider(), storeURL: URL? = nil) {
        self.provider = provider
        let url = storeURL ?? URL.applicationSupportDirectory.appending(path: "Cadence/Lyrics.sqlite")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        store = LyricsStore(url: url)
    }

    func storeImport(_ text: String, format: String, trackID: String) throws {
        guard text.utf8.count <= 2_097_152 else { throw LyricsParseError.tooLarge }
        guard let store else { throw LyricsParseError.invalid("The local lyric library is unavailable.") }
        try store.store(text: text, format: format, for: trackID)
    }

    func imported(trackID: String, duration: Double, estimate: Bool = true) throws -> LyricDocument? {
        guard let entry = store?.imported(for: trackID) else { return nil }
        return try LyricsParser.parse(entry.text, format: entry.format, duration: duration, estimate: estimate)
    }

    func lookup(title: String, artist: String, album: String, duration: Double,
                estimate: Bool = true, retryMissing: Bool = false) async throws -> LyricDocument? {
        let query = RecordingQuery(title: title, artist: artist, album: album, duration: duration)
        return try await lookupRecord(query, retryMissing: retryMissing)?.document(duration: duration, estimate: estimate)
    }

    func lookupRecord(_ query: RecordingQuery, retryMissing: Bool) async throws -> RemoteLyricsRecord? {
        try Task.checkCancellation()
        let key = query.cacheKey
        let reader = UUID()
        let task: Task<RemoteLyricsRecord?, Error>
        if let existing = pending[key] {
            task = existing.task
            pending[key]?.readers.insert(reader)
        } else {
            if !retryMissing {
                let now = Date()
                if let hit = memory[key], hit.expiry > now { return hit.record }
                if store?.isMissing(key, now: now) == true { return nil }
            }
            task = Task { try await fetchRecord(query, key: key) }
            pending[key] = PendingRequest(task: task, readers: [reader])
        }

        defer { release(reader, from: key) }
        return try await withTaskCancellationHandler {
            let result = try await task.value
            try Task.checkCancellation()
            return result
        } onCancel: {
            Task { await self.release(reader, from: key) }
        }
    }

    private func fetchRecord(_ query: RecordingQuery, key: String) async throws -> RemoteLyricsRecord? {
        try Task.checkCancellation()
        let response = try await provider.fetch(query)
        try Task.checkCancellation()
        memory.removeValue(forKey: key)
        if response.cacheable, response.record == nil {
            store?.recordMissing(key, now: Date())
        } else {
            store?.forgetMissing(key)
        }
        if response.cacheable, let record = response.record {
            if memory.count >= 24, let oldest = memory.min(by: { $0.value.expiry < $1.value.expiry })?.key {
                memory.removeValue(forKey: oldest)
            }
            memory[key] = (record, Date().addingTimeInterval(3600))
        }
        return response.record
    }

    private func release(_ reader: UUID, from key: String) {
        guard pending[key]?.readers.remove(reader) != nil, pending[key]?.readers.isEmpty == true else { return }
        pending.removeValue(forKey: key)?.task.cancel()
    }
}
