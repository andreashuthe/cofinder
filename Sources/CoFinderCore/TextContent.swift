import Foundation

public enum TextContent {
    /// Liefert den Text oder `nil`, wenn die Daten nach einer Binärdatei aussehen.
    public static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        if data.prefix(8192).contains(0) { return nil }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(data: data, encoding: .isoLatin1)
    }

    public struct Match: Equatable, Sendable {
        public let line: Int
        public let snippet: String
    }

    public static func firstMatch(of needle: String, in text: String, caseSensitive: Bool) -> Match? {
        let ns = text as NSString
        let found = ns.range(of: needle, options: caseSensitive ? [.literal] : [.caseInsensitive])
        guard found.location != NSNotFound else { return nil }
        let lineRange = ns.lineRange(for: NSRange(location: found.location, length: 0))
        let line = ns.substring(to: lineRange.location).utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }
        // Bei sehr langen Zeilen nur die Umgebung des Treffers zeigen.
        let start = max(lineRange.location, found.location - 60)
        let end = max(NSMaxRange(found), min(NSMaxRange(lineRange), found.location + 200))
        let safe = ns.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
        let snippet = ns.substring(with: safe)
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Match(line: line, snippet: snippet)
    }
}
