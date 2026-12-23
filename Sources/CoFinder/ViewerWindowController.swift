import AppKit
import CoFinderCore
import QuickLookUI
import UniformTypeIdentifiers

/// Fenster zum Ansehen, das sich mit Esc schließt.
final class ViewerWindow: NSWindow {
    override func sendEvent(_ event: NSEvent) {
        let isTyping = (firstResponder as? NSText)?.isFieldEditor ?? false
        if event.type == .keyDown, event.keyCode == 53, !isTyping {   // Esc
            performClose(nil)
            return
        }
        super.sendEvent(event)
    }
}

/// F3: zeigt eine Datei an, ohne sie ändern zu können.
@MainActor
final class ViewerWindowController: NSWindowController, NSWindowDelegate {
    private static var open: [ViewerWindowController] = []
    nonisolated private static let textLimit = 20 * 1024 * 1024

    private enum Content: @unchecked Sendable {
        /// `fileName` dient der Spracherkennung; `nil` bleibt einfarbig.
        case text(String, fileName: String?, truncated: Bool)
        case preview
    }

    static func show(_ url: URL, title: String) {
        let controller = ViewerWindowController(title: title)
        open.append(controller)
        controller.showWindow(nil)
        inBackground({ readContent(url) }) { result in
            guard case .success(let content) = result, controller.window != nil else { return }
            controller.display(content, url: url)
        }
    }

    private init(title: String) {
        let window = ViewerWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 640),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
        window.title = title
        window.subtitle = "Nur lesen"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    nonisolated private static func readContent(_ url: URL) -> Content {
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        if isDirectory.boolValue { return .preview }
        if ArchiveType.isArchive(url.lastPathComponent), let catalog = try? ArchiveCatalog.load(url) {
            let lines = catalog.allEntries.map { entry -> String in
                let size = entry.isDirectory ? "" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)
                return entry.path + (entry.isDirectory ? "/" : "\t\(size)")
            }
            return .text("\(lines.count) Einträge\n\n" + lines.joined(separator: "\n"), fileName: nil, truncated: false)
        }
        // Diese Formate sind technisch Text, sollen aber dargestellt werden.
        if ["pdf", "rtf", "svg"].contains(url.pathExtension.lowercased()) { return .preview }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return .preview }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: textLimit + 1), let text = TextContent.decode(data) else { return .preview }
        return .text(text, fileName: url.lastPathComponent, truncated: data.count > textLimit)
    }

    private func display(_ content: Content, url: URL) {
        switch content {
        case .text(let text, let fileName, let truncated):
            let code = CodeView(text: text, fileName: fileName)
            let textView = code.textView
            textView.isEditable = false
            textView.isSelectable = true
            textView.usesFindBar = true
            textView.isIncrementalSearchingEnabled = true
            window?.contentView = code
            window?.makeFirstResponder(textView)
            if truncated { window?.subtitle = "Nur lesen, die ersten 20 MB" }
        case .preview:
            let preview: QLPreviewView? = QLPreviewView(frame: .zero, style: .normal)
            guard let preview else { return }
            preview.autostarts = true
            preview.previewItem = url as NSURL
            window?.contentView = preview
            window?.makeFirstResponder(preview)
        }
    }

    /// F3 schließt die Ansicht wieder.
    @objc func viewFile(_ sender: Any?) { window?.performClose(nil) }
    @objc func closeTab(_ sender: Any?) { window?.performClose(nil) }

    /// ⌘F sucht hier im angezeigten Text.
    @objc func searchFiles(_ sender: Any?) {
        guard let textView = (window?.contentView as? CodeView)?.textView else { return }
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        textView.performTextFinderAction(item)
    }

    func windowWillClose(_ notification: Notification) {
        Self.open.removeAll { $0 === self }
    }
}
