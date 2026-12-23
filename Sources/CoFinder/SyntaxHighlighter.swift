import AppKit
import JavaScriptCore

/// Farbschema aus `themes.json`.
struct SyntaxTheme: Codable, Sendable {
    struct Rule: Codable, Sendable {
        let path: [[String]]
        let color: String?
        let bold: Bool?
        let italic: Bool?
    }
    let id: String
    let name: String
    let dark: Bool
    let background: String
    let foreground: String
    let rules: [Rule]
}

struct SyntaxLanguage: Sendable {
    let id: String
    let name: String
}

/// Färbt Quelltext mit highlight.js ein. Das Skript läuft in JavaScriptCore, ohne Netz- oder Dateizugriff.
final class SyntaxHighlighter: @unchecked Sendable {
    static let shared = SyntaxHighlighter()
    static let maximumLength = 1_000_000

    let themes: [SyntaxTheme]
    // JSContext darf nur von einem Thread zur selben Zeit benutzt werden.
    private let queue = DispatchQueue(label: "CoFinder.highlight", qos: .userInitiated)
    private lazy var engine: JSValue? = loadEngine()
    private lazy var languageList: [SyntaxLanguage] = {
        guard let json = engine?.invokeMethod("languages", withArguments: [])?.toString(),
              let pairs = try? JSONDecoder().decode([[String]].self, from: Data(json.utf8)) else { return [] }
        return pairs.filter { $0.count == 2 }.map { SyntaxLanguage(id: $0[0], name: $0[1]) }
    }()

    private init() {
        let data = Self.resource("themes", "json").flatMap { try? Data(contentsOf: $0) }
        themes = data.flatMap { try? JSONDecoder().decode([SyntaxTheme].self, from: $0) } ?? []
    }

    private static func resource(_ name: String, _ type: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: type, subdirectory: "Highlight")
    }

    private func loadEngine() -> JSValue? {
        guard let context = JSContext() else { return nil }
        for name in ["highlight.min", "glue"] {
            guard let url = Self.resource(name, "js"), let script = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            context.evaluateScript(script)
        }
        guard let engine = context.objectForKeyedSubscript("CoFinder"), engine.isObject else { return nil }
        return engine
    }

    // Die folgenden Methoden warten auf highlight.js und gehören deshalb in den Hintergrund.

    /// Kennung der Sprache oder leer, wenn die Datei kein erkannter Quelltext ist.
    func language(fileName: String, firstLine: String) -> String {
        queue.sync { engine?.invokeMethod("language", withArguments: [fileName, firstLine])?.toString() ?? "" }
    }

    func languages() -> [SyntaxLanguage] { queue.sync { languageList } }

    func theme(id: String) -> SyntaxTheme? { themes.first { $0.id == id } }

    /// `nil`, wenn der Text einfarbig bleiben soll.
    func highlight(_ text: String, language: String, theme: SyntaxTheme) -> NSAttributedString? {
        guard !language.isEmpty, text.utf16.count <= Self.maximumLength,
              let rules = try? JSONEncoder().encode(theme.rules) else { return nil }
        let json = queue.sync { () -> String? in
            guard let engine else { return nil }
            let result = engine.invokeMethod("highlight", withArguments: [text, language, String(decoding: rules, as: UTF8.self)])
            engine.context.exception = nil
            return result?.isString == true ? result?.toString() : nil
        }
        guard let json, let parts = try? JSONDecoder().decode([Int].self, from: Data(json.utf8)) else { return nil }

        let output = NSMutableAttributedString(string: text, attributes: Self.baseAttributes(theme))
        let styles = theme.rules.map { rule -> [NSAttributedString.Key: Any] in
            var style: [NSAttributedString.Key: Any] = [:]
            if let color = rule.color { style[.foregroundColor] = NSColor(hex: color) }
            if rule.bold == true || rule.italic == true {
                style[.font] = Self.font(bold: rule.bold == true, italic: rule.italic == true)
            }
            return style
        }
        output.beginEditing()
        for index in stride(from: 0, to: parts.count - 2, by: 3) {
            let range = NSRange(location: parts[index], length: parts[index + 1])
            guard styles.indices.contains(parts[index + 2]), NSMaxRange(range) <= output.length else { continue }
            output.addAttributes(styles[parts[index + 2]], range: range)
        }
        output.endEditing()
        return output
    }

    static func baseAttributes(_ theme: SyntaxTheme?) -> [NSAttributedString.Key: Any] {
        [.font: font(bold: false, italic: false),
         .foregroundColor: theme.map { NSColor(hex: $0.foreground) } ?? NSColor.textColor]
    }

    private static func font(bold: Bool, italic: Bool) -> NSFont {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: bold ? .semibold : .regular)
        guard italic else { return font }
        let traits = font.fontDescriptor.symbolicTraits.union(.italic)
        return NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: 12) ?? font
    }
}

extension NSColor {
    /// Erwartet `#RRGGBB`.
    convenience init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}
