import Foundation

struct RenderScene {
    let document: LyricDocument
    let style: MotionStyle
    init(document: LyricDocument, style: MotionStyle) {
        self.document = document
        self.style = style
    }
}

enum LyricMotif: String, CaseIterable {
    case route, place, phone, money, time, photograph, weather, music, love, light, orbit, wave, none

    var caption: String {
        switch self {
        case .route: "On the way"
        case .place: "Pinned place"
        case .phone: "Voice call"
        case .money: "Lyric transfer"
        case .time: "Timepiece"
        case .photograph: "Contact sheet"
        case .weather: "Weather study"
        case .music: "Sound recording"
        case .love: "For you"
        case .light: "Light study"
        case .orbit: "Night sky"
        case .wave: "Waveform"
        case .none: ""
        }
    }

    private static let lexicon: [(LyricMotif, [String])] = [
        (.route, ["on the way", "take me home", "drive", "driving", "avenue", "highway", "road", "route", "turning", "streets", "street", "destination"]),
        (.phone, ["call me", "call you", "calling", "ringtone", "phone", "dial", "call"]),
        (.money, ["pay me", "dollar", "dollars", "change", "money", "spend", "spent", "coins", "cash"]),
        (.time, ["midnight", "time", "clock", "hours", "minute", "seconds", "countdown", "late"]),
        (.photograph, ["photograph", "picture", "camera", "photo", "snapshot"]),
        (.place, ["where are you", "city", "station", "corner", "home", "downtown", "address", "place"]),
        (.weather, ["rain", "raining", "cloud", "clouds", "storm", "snow", "sunshine", "weather", "thunder"]),
        (.music, ["on the radio", "music", "record", "radio", "song", "sing", "beat", "sound", "stereo", "rhythm", "frequency"]),
        (.love, ["heart", "love", "loved", "kiss"]),
        (.light, ["neon", "light", "lights", "glow", "spark", "bright", "signal", "electric"]),
        (.orbit, ["moon", "stars", "star", "orbit", "gravity", "satellite", "night", "sky"]),
        (.wave, ["ocean", "wave", "waves", "water", "sea"])
    ]

    static func classify(_ phrase: String) -> LyricMotif {
        let normalized = " " + phrase.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ") + " "
        var result = Self.none
        var highest = 0
        for (motif, patterns) in lexicon {
            let score = patterns.reduce(0) { sum, pattern in
                sum + (normalized.contains(" " + pattern + " ") ? (pattern.contains(" ") ? 5 : 2) : 0)
            }
            if score > highest { highest = score; result = motif }
        }
        return result
    }
}

struct MessagePhrase {
    let firstLine: Int
    var lastLine: Int
    let start: Double
    var end: Double
    var words: [LyricWord]
    var text: String
    var motif: LyricMotif
    let outgoing: Bool
}

/// Compiled once on document changes. Playback sampling and all camera poses are stateless.
struct ScorePlan {
    let words: [LyricWord]
    let motifs: [LyricMotif]
    let lineMotifs: [LyricMotif]
    let wordLine: [Int]
    let messages: [MessagePhrase]
    let sections: [MotionStyle]
    init(_ doc: LyricDocument) {
        words = doc.words
        motifs = words.map { LyricMotif.classify($0.text) }
        lineMotifs = doc.lines.map { LyricMotif.classify($0.text) }
        wordLine = doc.wordLineIndices
        var conversation = [MessagePhrase]()
        for (index, phrase) in doc.lines.enumerated() {
            let lyric = phrase.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let last = conversation.last
            let question = lyric.contains("?")
            let motif = lineMotifs[index]
            let continues = last.map {
                !$0.text.hasSuffix("?") && !$0.text.hasSuffix("!") && !$0.text.hasSuffix(".")
                    && !question && phrase.start - $0.end < 0.35 && $0.text.count + lyric.count < 66
                    && ($0.motif == .none || motif == .none || $0.motif == motif)
            } ?? false
            if continues && !conversation.isEmpty {
                let i = conversation.count - 1
                conversation[i].lastLine = index
                conversation[i].text += " " + lyric
                conversation[i].end = phrase.end
                conversation[i].words += phrase.words
                if conversation[i].motif == .none { conversation[i].motif = motif }
            } else {
                let firstPerson = lyric.lowercased().hasPrefix("i ") || lyric.lowercased().hasPrefix("i’") || lyric.lowercased().hasPrefix("we ")
                let outgoing = !question && (last?.text.hasSuffix("?") == true || firstPerson ||
                    (conversation.count > 1 && !conversation[conversation.count - 1].outgoing && !conversation[conversation.count - 2].outgoing))
                conversation.append(MessagePhrase(firstLine: index, lastLine: index, start: phrase.start,
                                                  end: phrase.end, words: phrase.words, text: lyric, motif: motif, outgoing: outgoing))
            }

        }
        messages = conversation
        sections = AutoSequence.select(doc.lines)
    }

    func restPose(at time: Double) -> (index: Int, visibility: Double)? {
        var lo = 0, hi = words.count
        while lo < hi {
            let mid = (lo+hi)/2
            if words[mid].start <= time { lo = mid+1 } else { hi = mid }
        }
        guard lo > 0 else { return nil }
        let prior = words[lo-1], elapsed = time-prior.end
        guard elapsed >= 0 else { return nil }
        // Short breaths carry the drum forward with the highlight extinguished.
        if lo < words.count && words[lo].start-prior.end <= 0.36 { return (lo-1,1) }
        guard elapsed < 0.20 else { return nil }
        return (lo-1,1-ease(elapsed/0.20))
    }

    func messageIndex(at time: Double) -> Int? {
        var lo = 0, hi = messages.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if messages[mid].start <= time { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }
}
