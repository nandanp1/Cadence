import Foundation
import Yams

enum LyricsParseError: LocalizedError, Equatable {
    case empty, tooLarge, invalid(String)

    var errorDescription: String? {
        switch self {
        case .empty: "This file contains no lyric cues."
        case .tooLarge: "The lyric document exceeds the 2 MB import limit."
        case .invalid(let message): message
        }
    }
}

struct WordCue {
    var text: String
    var start: Double
    var end: Double?
}

struct LineCue {
    var text: String
    var start: Double
    var end: Double?
    var words: [WordCue] = []
}

enum LyricsParser {
    static func parse(_ text: String, format: String, duration: Double, estimate: Bool = true) throws -> LyricDocument {
        guard text.utf8.count <= 2_097_152 else { throw LyricsParseError.tooLarge }
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        guard !source.isEmpty else { throw LyricsParseError.empty }
        let kind = format.lowercased().split(separator: ".").last.map(String.init) ?? ""
        let safeDuration = duration.isFinite ? max(0, duration) : 0
        switch kind {
        case "yaml", "yml", "lyricsfile":
            return try yaml(source, duration: safeDuration, estimate: estimate)
        case "ttml", "xml", "dfxp", "ttml2":
            return try finish(TTMLReader.read(source), duration: safeDuration, estimate: estimate)
        case "lrc", "elrc":
            return try lrc(source, duration: safeDuration, estimate: estimate)
        case "txt", "text", "plain":
            return try plain(source, duration: safeDuration, estimate: estimate)
        default:
            if source.hasPrefix("<") { return try parse(source, format: "ttml", duration: safeDuration, estimate: estimate) }
            if source.range(of: #"(?m)^\s*version\s*:"#, options: .regularExpression) != nil {
                return try yaml(source, duration: safeDuration, estimate: estimate)
            }
            if lineTag.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)) != nil {
                return try lrc(source, duration: safeDuration, estimate: estimate)
            }
            return try plain(source, duration: safeDuration, estimate: estimate)
        }
    }

    private struct Lyricsfile: Decodable {
        struct Metadata: Decodable {
            let title: String
            let artist: String
            let instrumental: Bool?
            let duration_ms: Int?
        }
        struct Word: Decodable {
            let text: String
            let start_ms: Int
            let end_ms: Int?
        }
        struct Line: Decodable {
            let text: String
            let start_ms: Int
            let end_ms: Int?
            let words: [Word]?
        }
        let version: String
        let metadata: Metadata
        let lines: [Line]?
        let plain: String?
    }

    private static func yaml(_ text: String, duration: Double, estimate: Bool) throws -> LyricDocument {
        let file = try YAMLDecoder().decode(Lyricsfile.self, from: text)
        guard file.version == "1.0" else { throw LyricsParseError.invalid("Unsupported Lyricsfile version \(file.version).") }
        if file.metadata.instrumental == true { return LyricDocument(lines: [], quality: .instrumental) }
        let total = duration > 0 ? duration : Double(file.metadata.duration_ms ?? 0) / 1000
        guard let lines = file.lines, !lines.isEmpty else {
            return try plain(file.plain ?? "", duration: total, estimate: estimate)
        }
        func time(_ start: Int, _ end: Int?) throws -> (Double, Double?) {
            guard start >= 0, end.map({ $0 >= start }) ?? true else {
                throw LyricsParseError.invalid("A Lyricsfile cue has a negative or reversed time.")
            }
            return (Double(start) / 1000, end.map { Double($0) / 1000 })
        }
        let cues = try lines.map { line in
            let (start, end) = try time(line.start_ms, line.end_ms)
            let words = try (line.words ?? []).map { word in
                let (begin, finish) = try time(word.start_ms, word.end_ms)
                return WordCue(text: word.text, start: begin, end: finish)
            }
            return LineCue(text: line.text, start: start, end: end, words: words)
        }
        return try finish(cues, duration: total, estimate: estimate)
    }

    // Fixed patterns compiled once, including Unicode-safe capture ranges.
    private static let lineTag = try! NSRegularExpression(pattern: #"\[(\d{1,4}:\d{2}(?:[.:]\d{1,3})?)\]"#)
    private static let wordTag = try! NSRegularExpression(pattern: #"<(\d{1,4}:\d{2}(?:[.:]\d{1,3})?)>"#)
    private static let offsetTag = try! NSRegularExpression(pattern: #"(?i)\[offset:\s*([+-]?\d+)\s*\]"#)

    private static func lrcTime(_ string: String) -> Double {
        let parts = string.split(separator: ":")
        var seconds = Double(parts[1]) ?? 0
        if parts.count == 3 { seconds += Double("0." + parts[2]) ?? 0 }
        return (Double(parts[0]) ?? 0) * 60 + seconds
    }

    private static func lrc(_ text: String, duration: Double, estimate: Bool) throws -> LyricDocument {
        let source = text as NSString
        let offset = offsetTag.firstMatch(in: text, range: NSRange(location: 0, length: source.length))
            .flatMap { Double(source.substring(with: $0.range(at: 1))) }.map { $0 / 1000 } ?? 0
        var cues: [LineCue] = []
        for raw in text.components(separatedBy: .newlines) {
            let string = raw as NSString
            let tags = lineTag.matches(in: raw, range: NSRange(location: 0, length: string.length))
            guard let first = tags.first, let last = tags.last else { continue }
            let body = string.substring(from: NSMaxRange(last.range)) as NSString
            let bodyString = body as String
            let wordTags = wordTag.matches(in: bodyString, range: NSRange(location: 0, length: body.length))
            let firstTime = lrcTime(string.substring(with: first.range(at: 1)))
            for tag in tags {
                let time = lrcTime(string.substring(with: tag.range(at: 1)))
                let shift = time - firstTime - offset
                var words: [WordCue] = []
                var explicitEnd: Double?
                if let firstWord = wordTags.first {
                    let prefix = body.substring(to: firstWord.range.location)
                    if !prefix.trimmingCharacters(in: .whitespaces).isEmpty {
                        words.append(WordCue(text: prefix, start: max(0, time - offset)))
                    }
                }
                for (index, mark) in wordTags.enumerated() {
                    let from = NSMaxRange(mark.range)
                    let to = index + 1 < wordTags.count ? wordTags[index + 1].range.location : body.length
                    let word = body.substring(with: NSRange(location: from, length: to - from))
                    let start = max(0, lrcTime(body.substring(with: mark.range(at: 1))) + shift)
                    if word.trimmingCharacters(in: .whitespaces).isEmpty {
                        if index == wordTags.count - 1 { explicitEnd = start }
                    } else { words.append(WordCue(text: word, start: start)) }
                }
                let line = wordTag.stringByReplacingMatches(in: bodyString, range: NSRange(location: 0, length: body.length), withTemplate: "")
                cues.append(LineCue(text: line, start: max(0, time - offset), end: explicitEnd, words: words))
            }
        }
        return try finish(cues, duration: duration, estimate: estimate)
    }

    static func plain(_ text: String, duration: Double, estimate: Bool) throws -> LyricDocument {
        let rows = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !rows.isEmpty else { throw LyricsParseError.empty }
        guard estimate && duration > 0 else {
            return LyricDocument(lines: rows.map { LyricLine(text: $0, start: 0, end: 0, words: []) }, quality: .plain)
        }
        let weights = rows.map { line in line.split(whereSeparator: \.isWhitespace).reduce(1.0) { $0 + weight(String($1)) } }
        let total = weights.reduce(0, +)
        var cursor = 0.0
        let cues = rows.enumerated().map { i, text in
            let start = cursor
            cursor += duration * weights[i] / total
            return LineCue(text: text, start: start, end: cursor)
        }
        return try finish(cues, duration: duration, estimate: true)
    }

    static func finish(_ source: [LineCue], duration: Double, estimate: Bool) throws -> LyricDocument {
        let cues = source.sorted { $0.start < $1.start }
        var lines: [LyricLine] = []
        var authored = false
        var containsPhrase = false
        var inferred = false
        var untimed = false
        for (i, cue) in cues.enumerated() {
            let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue } // Empty LRC timestamps still bound the preceding line.
            let next = i + 1 < cues.count ? cues[i + 1].start : (duration > cue.start ? duration : cue.start + 4)
            let sorted = cue.words.sorted { $0.start < $1.start }
            let last = sorted.last
            let end = max(cue.start, cue.end ?? max(next, last?.end ?? last?.start ?? cue.start))
            var words = sorted.enumerated().compactMap { index, word -> LyricWord? in
                let content = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !content.isEmpty else { return nil }
                let nextWord = index + 1 < sorted.count ? sorted[index + 1].start : end
                return LyricWord(text: content, start: word.start, end: max(word.start, word.end ?? nextWord))
            }
            if !words.isEmpty {
                authored = true
                let covered = words.map(\.text).joined().filter { !$0.isWhitespace }
                if text.filter({ !$0.isWhitespace }) != covered { untimed = true }
                containsPhrase = containsPhrase || words.contains { $0.text.contains(where: \.isWhitespace) }
            } else if estimate {
                words = estimatedWords(text, start: cue.start, end: end)
                inferred = true
            } else {
                untimed = true
            }
            lines.append(LyricLine(text: text, start: cue.start, end: end, words: words))
        }
        guard !lines.isEmpty else { throw LyricsParseError.empty }
        let authoredQuality: SyncQuality = containsPhrase ? .segment : .word
        let quality: SyncQuality = authored ? ((inferred || untimed) ? .mixed : authoredQuality) : (inferred ? .estimated : .line)
        return LyricDocument(lines: lines, quality: quality)
    }

    private static func weight(_ text: String) -> Double {
        let scalars = text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        var vowels = 0
        var previousVowel = false
        for char in scalars {
            let vowel = "aeiouy".contains(char)
            if vowel && !previousVowel { vowels += 1 }
            previousVowel = vowel
        }
        let punctuation = text.last.map { ".,?!:;—".contains($0) } ?? false
        return Double(max(1, vowels, (scalars.count + 3) / 5)) + (punctuation ? 0.45 : 0)
    }

    private static func estimatedWords(_ text: String, start: Double, end: Double) -> [LyricWord] {
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let weights = tokens.map(weight)
        let total = max(1, weights.reduce(0, +))
        var cursor = start
        return tokens.enumerated().map { i, token in
            let begin = cursor
            cursor = i == tokens.count - 1 ? end : cursor + (end - start) * weights[i] / total
            return LyricWord(text: token, start: begin, end: cursor, estimated: true)
        }
    }
}
