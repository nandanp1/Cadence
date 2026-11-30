import Foundation

/// A compact edit decision list compiled from the lyric score. Edits fall at the
/// starts of phrases; matching hooks keep their treatment on later appearances.
enum AutoSequence {
    private struct Phrase {
        let canonical: String
        let words: Int
        let duration: Double
        let held: Double
        let question: Bool
        let motif: LyricMotif
    }

    static func select(_ lines: [LyricLine]) -> [MotionStyle] {
        guard !lines.isEmpty else { return [] }
        let phrases = lines.map { line in
            let tokens = line.text.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"en_US_POSIX"))
                .lowercased().split(whereSeparator:{ !$0.isLetter && !$0.isNumber })
            return Phrase(canonical:tokens.joined(separator:" "), words:max(1,tokens.count),
                          duration:max(0.06,line.end-line.start),
                          held:line.words.map { max(0,$0.end-$0.start) }.max() ?? 0,
                          question:line.text.contains("?") || line.text.contains("？"), motif:LyricMotif.classify(line.text))
        }
        var occurrences: [String: [Int]] = [:]
        for (i, phrase) in phrases.enumerated() where phrase.words >= 2 && !phrase.canonical.isEmpty {
            occurrences[phrase.canonical,default:[]].append(i)
        }
        let hook = phrases.enumerated().map { i, phrase in
            guard let indices=occurrences[phrase.canonical], let first=indices.first, let last=indices.last else { return false }
            return i-first >= 3 || last-i >= 3
        }
        var groups = [0]
        for i in 1..<lines.count {
            let previous = i-1, start = groups.last!
            let elapsed = lines[i].start-lines[start].start
            let gap = lines[i].start-lines[previous].end
            // A long instrumental rest always opens a new section. A pickup alone does not.
            let hookArrives = hook[i] && !hook[previous] && i-start >= 2 && elapsed >= 3.2
            let clauseEnded = lines[previous].text.last.map { ".!?。！？".contains($0) } == true
            let phraseEdit = elapsed >= 6 && i-start >= 3 && clauseEnded
            if gap >= 1.6 || hookArrives || phraseEdit || elapsed >= 12 { groups.append(i) }
        }
        groups.append(lines.count)
        var styles = [MotionStyle](repeating:.fisheyeVisual,count:lines.count)
        for k in 0..<(groups.count-1) {
            let start=groups[k], end=groups[k+1]
            let segment=phrases[start..<end]
            let totalDuration=segment.reduce(0.0) { $0+$1.duration }
            let rate=Double(segment.reduce(0) { $0+$1.words })/max(0.1,totalDuration)
            let longest=segment.map(\.held).max() ?? 0
            let hasQuestions=segment.contains(where: \.question)
            let drawn=segment.reduce(0) { $0+($1.motif == .none ? 0 : 1) }
            let scene: MotionStyle
            if hook[start..<end].contains(true) { scene = .fisheyeVisual }
            else if rate >= 3.6 { scene = .editorial }
            else if rate <= 1.18 || (k == groups.count-2 && longest >= 1.45 && rate < 2.0) { scene = .minimalCinema }
            else if rate >= 2.6 && longest < 0.9 { scene = .elasticType }
            else if !hasQuestions && drawn >= max(2,(segment.count+1)/2) { scene = .visual }
            else { scene = .fisheyeVisual }
            for index in start..<end { styles[index]=scene }
        }
        return styles
    }
}

/// At an edit both layers describe the same current word. A short outgoing ink impression
/// bridges type treatments while the incoming composition takes over at the authored onset.
struct AutoCut: Equatable {
    var outgoing: MotionStyle?
    var shadow = 0.0
    var shift = 0.0
    var zoom = 1.0

    init(line: Int, styles: [MotionStyle], lines: [LyricLine], time: Double, motion: Double, speed: Double) {
        guard lines.indices.contains(line), styles.indices.contains(line), motion > 0 else { return }
        let phrase = lines[line]
        let duration = max(0.02,phrase.end-phrase.start)
        let cutLength = min(0.25/max(0.35,speed),duration*0.43)
        let gain = min(1.5,motion)
        if line > 0, styles[line] != styles[line-1], time < phrase.start+cutLength {
            let p = ease((time-phrase.start)/cutLength)
            let tail = (1-p)*gain
            // A hard rest has no outgoing ink. Its quiet section enters with a gentle push.
            if phrase.start-lines[line-1].end < 0.8 {
                outgoing = styles[line-1]
                shadow = 0.22*tail
            }
            shift = (styles[line] == .editorial ? -25 : 18)*tail
            zoom = 1-0.055*tail
        } else if line+1 < styles.count, styles[line+1] != styles[line] {
            let endLength = min(cutLength*0.66,duration*0.25)
            let anticipation = ease((time-phrase.end+endLength)/endLength)*gain
            zoom = 1+0.035*anticipation
            shift = -7*anticipation
        }
    }
}
