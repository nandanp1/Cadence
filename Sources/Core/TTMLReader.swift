import Foundation

/// A lyric-oriented TTML reader. Parallel containers use parent-relative begin/end times.
/// Apple Music exports use absolute media times, including on spans inside timed paragraphs.
final class TTMLReader: NSObject, XMLParserDelegate {
    private struct Element {
        let name: String
        let start: Double
        let end: Double?
        let explicitStart: Bool
        var span: WordCue?
    }

    private var stack: [Element] = []
    private var paragraph: LineCue?
    private var cues: [LineCue] = []
    private var frameRate = 30.0
    private var subFrameRate = 1.0
    private var tickRate = 1.0
    private var absoluteMediaTimes = false
    private var failure: LyricsParseError?

    static func read(_ source: String) throws -> [LineCue] {
        guard source.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil else {
            throw LyricsParseError.invalid("External document types are unsupported in TTML.")
        }
        let parser = XMLParser(data: Data(source.utf8))
        parser.shouldResolveExternalEntities = false
        let reader = TTMLReader()
        parser.delegate = reader
        let valid = parser.parse()
        if let failure = reader.failure { throw failure }
        guard valid else { throw parser.parserError ?? LyricsParseError.invalid("Invalid TTML document.") }
        return reader.cues
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = Self.local(elementName)
        let localized = Dictionary(attributes.map { (Self.local($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        guard stack.count < 64 else { fail("TTML nesting exceeds 64 elements.", parser); return }
        if name == "tt" {
            absoluteMediaTimes = attributes.contains { $0.key.hasPrefix("xmlns:") && $0.value.lowercased().contains("itunes.apple.com") }
            let fps = Double(localized["frameRate"] ?? "")
            frameRate = max(1, fps ?? 30)
            if let m = localized["frameRateMultiplier"]?.split(separator: " "), m.count == 2,
               let n = Double(m[0]), let d = Double(m[1]), n > 0, d > 0 { frameRate *= n / d }
            subFrameRate = max(1, Double(localized["subFrameRate"] ?? "") ?? 1)
            tickRate = max(1, Double(localized["tickRate"] ?? "") ?? (fps == nil ? 1 : frameRate * subFrameRate))
        }
        if localized["timeContainer"] == "seq" {
            fail("This TTML uses sequential containers. Export parallel lyric cues for import.", parser)
            return
        }
        let parent = stack.last
        let origin = absoluteMediaTimes ? 0 : (parent?.start ?? 0)
        let begin = localized["begin"].flatMap(parseTime)
        let stop = localized["end"].flatMap(parseTime)
        let duration = localized["dur"].flatMap(parseTime)
        for (key, parsed) in [("begin", begin), ("end", stop), ("dur", duration)] where localized[key] != nil && parsed == nil {
            fail("Invalid TTML \(key) time.", parser)
            return
        }
        let start = begin.map { origin + $0 } ?? parent?.start ?? 0
        let ownEnd = stop.map { origin + $0 } ?? duration.map { start + $0 }
        let end: Double?
        if let parentEnd = parent?.end { end = min(parentEnd, ownEnd ?? parentEnd) } else { end = ownEnd }
        var element = Element(name: name, start: start, end: end, explicitStart: begin != nil)
        if name == "p" { paragraph = LineCue(text: "", start: start, end: end) }
        if name == "span", paragraph != nil, begin != nil { element.span = WordCue(text: "", start: start, end: end) }
        if name == "br" { append("\n") }
        stack.append(element)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { append(string) }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard let element = stack.popLast() else { return }
        if let span = element.span, !span.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            paragraph?.words.append(span)
        }
        if element.name == "p", var line = paragraph {
            if !element.explicitStart, let earliest = line.words.map(\.start).min() { line.start = earliest }
            if line.end == nil, let last = line.words.max(by: { $0.start < $1.start }) { line.end = last.end }
            line.text = line.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            cues.append(line)
            paragraph = nil
        }
    }

    private func append(_ text: String) {
        guard paragraph != nil else { return }
        paragraph?.text += text
        if let index = stack.lastIndex(where: { $0.span != nil }) { stack[index].span?.text += text }
    }

    private func fail(_ message: String, _ parser: XMLParser) {
        failure = .invalid(message)
        parser.abortParsing()
    }

    private static func local(_ qualified: String) -> String {
        qualified.split(separator: ":").last.map(String.init) ?? qualified
    }

    private func parseTime(_ raw: String) -> Double? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains(":") {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false)
            guard (2...4).contains(parts.count),
                  let second = Double(parts[parts.count == 2 ? 1 : 2]), second >= 0, second < 60 else { return nil }
            let h = parts.count == 2 ? 0 : Double(parts[0])
            let m = Double(parts[parts.count == 2 ? 0 : 1])
            guard let h, let m, h >= 0, m >= 0 else { return nil }
            var base = h * 3600 + m * 60 + second
            if parts.count == 4 {
                let frame = parts[3].split(separator: ".")
                guard let first = frame.first, let f = Double(first), f >= 0 else { return nil }
                let sub = frame.count == 2 ? Double(frame[1]) : 0
                guard let sub else { return nil }
                base += (f + sub / subFrameRate) / frameRate
            }
            return base.isFinite ? base : nil
        }
        for (suffix, scale) in [("ms", 0.001), ("s", 1.0), ("m", 60.0), ("h", 3600.0), ("f", 1 / frameRate), ("t", 1 / tickRate)] where text.hasSuffix(suffix) {
            guard let value = Double(text.dropLast(suffix.count)), value >= 0, value.isFinite else { return nil }
            return value * scale
        }
        return text == "0" ? 0 : nil
    }
}
