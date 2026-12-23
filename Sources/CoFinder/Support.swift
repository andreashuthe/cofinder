import AppKit
import CoFinderCore

/// Arbeit im Hintergrund, Ergebnis auf dem Hauptthread.
func inBackground<T>(_ work: @escaping @Sendable () throws -> T,
                     then finish: @escaping @MainActor (Result<T, Error>) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        let result = Result { try work() }
        DispatchQueue.main.async { finish(result) }
    }
}

enum Preferences {
    private static var store: UserDefaults { .standard }

    static var showHidden: Bool {
        get { store.bool(forKey: "showHidden") }
        set { store.set(newValue, forKey: "showHidden") }
    }
    static var foldersFirst: Bool {
        get { store.object(forKey: "foldersFirst") as? Bool ?? true }
        set { store.set(newValue, forKey: "foldersFirst") }
    }
    /// Dateiendung (klein, ohne Punkt) → Pfad des Programms für F4.
    static var editors: [String: String] {
        get { store.dictionary(forKey: "editors") as? [String: String] ?? [:] }
        set { store.set(newValue, forKey: "editors") }
    }
    static var syntaxColors: Bool {
        get { store.object(forKey: "syntaxColors") as? Bool ?? true }
        set { store.set(newValue, forKey: "syntaxColors") }
    }
    /// Für helles und dunkles Erscheinungsbild gilt je ein eigenes Theme.
    static func theme(dark: Bool) -> String {
        store.string(forKey: dark ? "theme.dark" : "theme.light") ?? (dark ? "github-dark" : "github")
    }
    static func setTheme(_ id: String, dark: Bool) { store.set(id, forKey: dark ? "theme.dark" : "theme.light") }

    /// Anteil der linken Hälfte an der Breite, anfangs genau die Mitte.
    static var paneFraction: Double {
        get {
            let value = store.object(forKey: "paneFraction") as? Double ?? 0.5
            return min(max(value, 0.1), 0.9)
        }
        set { store.set(newValue, forKey: "paneFraction") }
    }

    /// Sichtbare Spalten nach dem Namen, in ihrer Reihenfolge. Gilt für beide Hälften.
    static var columns: [String] {
        get {
            let known = Set(ListColumn.all.map(\.id))
            return (store.stringArray(forKey: "columns") ?? ["date", "size", "kind"]).filter(known.contains)
        }
        set { store.set(newValue, forKey: "columns") }
    }
    /// Vom Nutzer gezogene Spaltenbreiten, je Hälfte und Spalte.
    static var columnWidths: [String: Double] {
        get { store.dictionary(forKey: "columnWidths") as? [String: Double] ?? [:] }
        set { store.set(newValue, forKey: "columnWidths") }
    }

    static var favorites: [String] {
        get { store.stringArray(forKey: "favorites") ?? [] }
        set { store.set(newValue, forKey: "favorites") }
    }
    static func lastFolder(_ side: String) -> URL? {
        guard let path = store.string(forKey: "lastFolder.\(side)") else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    static func setLastFolder(_ url: URL, _ side: String) { store.set(url.path, forKey: "lastFolder.\(side)") }
}

extension Notification.Name {
    static let viewOptionsChanged = Notification.Name("CoFinder.viewOptionsChanged")
    static let columnsMoved = Notification.Name("CoFinder.columnsMoved")
    static let filesChanged = Notification.Name("CoFinder.filesChanged")
    static let favoritesChanged = Notification.Name("CoFinder.favoritesChanged")
}

@MainActor
enum Dialogs {
    static func error(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    static func confirm(_ title: String, _ detail: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Abbrechen")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func text(_ title: String, value: String, button: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Abbrechen")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let result = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    /// Prüft einen neuen Datei- oder Ordnernamen.
    static func fileName(_ title: String, value: String, button: String) -> String? {
        guard let name = text(title, value: value, button: button) else { return nil }
        guard !name.contains("/"), name != ".", name != ".." else {
            error("Dieser Name ist nicht erlaubt.", "Namen dürfen keinen Schrägstrich enthalten.")
            return nil
        }
        return name
    }
}

/// Meldet Änderungen in einem Ordner.
final class DirectoryWatcher {
    private let source: DispatchSourceFileSystemObject

    init?(_ url: URL, onChange: @escaping () -> Void) {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { onChange() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit { source.cancel() }
}
