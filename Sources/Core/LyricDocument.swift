import Foundation

enum SyncQuality: String, Codable, Sendable {
    case word, segment, line, estimated, mixed, plain, instrumental

    var label: String {
        switch self {
        case .word: "Word synchronized"
        case .segment: "Segment synchronized"
        case .line: "Line synchronized"
        case .estimated: "Estimated timing"
        case .mixed: "Mixed timing"
        case .plain: "Unsynchronized text"
        case .instrumental: "Instrumental"
        }
    }
}

struct LyricWord: Codable, Equatable, Sendable {
    var text: String
    var start: Double
    var end: Double
    var estimated: Bool = false
}

struct LyricLine: Codable, Equatable, Sendable {
    var text: String
    var start: Double
    var end: Double
    var words: [LyricWord]
}

struct LyricSample: Equatable, Sendable {
    var lineIndex: Int?
    var wordIndex: Int?
    var wordProgress: Double = 0
}

/// Playback uses half-open intervals. Explicit ends create real gaps between vocals.
/// Prefix maxima keep an earlier overlapping voice eligible after a shorter voice finishes.
struct LyricDocument: Sendable {
    let id = UUID()
    let lines: [LyricLine]
    let words: [LyricWord]
    let quality: SyncQuality
    let wordLineIndices: [Int]
    private let lineEnds: [Double]
    private let wordIndices: [[Int]]
    private let wordEnds: [[Double]]

    init(lines: [LyricLine], quality: SyncQuality) {
        self.quality = quality
        let sorted = lines.sorted { $0.start < $1.start }.map {
            LyricLine(text: $0.text, start: $0.start, end: $0.end, words: $0.words.sorted { $0.start < $1.start })
        }
        self.lines = sorted
        self.lineEnds = Self.prefixMaxima(sorted.map(\.end))
        self.wordEnds = sorted.map { Self.prefixMaxima($0.words.map(\.end)) }
        let indexed = sorted.enumerated().flatMap { line, value in
            value.words.map { (line: line, word: $0) }
        }.sorted { $0.word.start < $1.word.start }
        self.words = indexed.map(\.word)
        self.wordLineIndices = indexed.map(\.line)
        var indices = [[Int]](repeating: [], count: lines.count)
        for (index, entry) in indexed.enumerated() { indices[entry.line].append(index) }
        self.wordIndices = indices
    }

    func sample(at time: Double) -> LyricSample {
        guard quality != .plain, time.isFinite,
              let line = active(in: lines, prefixEnds: lineEnds, at: time, start: \.start, end: \.end) else {
            return LyricSample()
        }
        guard let local = active(in: lines[line].words, prefixEnds: wordEnds[line], at: time, start: \.start, end: \.end) else {
            return LyricSample(lineIndex: line)
        }
        let word = lines[line].words[local]
        return LyricSample(lineIndex: line, wordIndex: wordIndices[line][local],
                           wordProgress: min(1, max(0, (time - word.start) / max(0.001, word.end - word.start))))
    }

    private static func prefixMaxima(_ values: [Double]) -> [Double] {
        var maximum = -Double.infinity
        return values.map { maximum = max(maximum, $0); return maximum }
    }

    private func active<T>(in values: [T], prefixEnds: [Double], at time: Double,
                           start: KeyPath<T, Double>, end: KeyPath<T, Double>) -> Int? {
        var low = 0
        var high = values.count
        while low < high {
            let middle = (low + high) / 2
            if values[middle][keyPath: start] <= time { low = middle + 1 } else { high = middle }
        }
        var candidate = low - 1
        while candidate >= 0 && prefixEnds[candidate] > time {
            if values[candidate][keyPath: end] > time { return candidate }
            candidate -= 1
        }
        return nil
    }
}
