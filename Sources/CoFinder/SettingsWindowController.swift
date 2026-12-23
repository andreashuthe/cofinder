import AppKit
import UniformTypeIdentifiers

/// Legt fest, welches Programm F4 je Dateiendung öffnet.
@MainActor
final class SettingsWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private var extensions: [String] { Preferences.editors.keys.sorted() }

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 340),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Einstellungen"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        buildContent()
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    private func buildContent() {
        let info = NSTextField(wrappingLabelWithString:
            "F4 öffnet Dateien mit dem Programm aus dieser Liste. Für alle anderen gilt das Standardprogramm von macOS.")
        for (id, title, width) in [("ext", "Dateiendung", 110.0), ("app", "Programm", 300.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let buttons = NSStackView(views: [
            NSButton(title: "Hinzufügen …", target: self, action: #selector(addEntry)),
            NSButton(title: "Entfernen", target: self, action: #selector(removeEntry))
        ])
        let stack = NSStackView(views: [info, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        window?.contentView = stack
        for row in [info, scroll] as [NSView] {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36).isActive = true
        }
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
    }

    @objc private func addEntry() {
        guard let input = Dialogs.text("Für welche Dateiendung?", value: "", button: "Programm wählen …") else { return }
        let ext = input.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "*. "))
        guard !ext.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Auswählen"
        guard panel.runModal() == .OK, let app = panel.url else { return }
        Preferences.editors[ext] = app.path
        table.reloadData()
    }

    @objc private func removeEntry() {
        let names = extensions
        guard names.indices.contains(table.selectedRow) else { return }
        Preferences.editors[names[table.selectedRow]] = nil
        table.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { extensions.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let ext = extensions[row]
        if tableColumn?.identifier.rawValue == "ext" { return NSTextField(labelWithString: "." + ext) }
        let path = Preferences.editors[ext] ?? ""
        return NSTextField(labelWithString: FileManager.default.displayName(atPath: path))
    }
}
