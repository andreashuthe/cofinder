import AppKit
import CoFinderCore

/// Suche nach Dateinamen und Dateiinhalt.
@MainActor
final class SearchWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var onReveal: (Location, String) -> Void = { _, _ in }

    private var root: Location
    private var search: ContentSearch?
    private var hits: [SearchHit] = []

    private let rootLabel = NSTextField(labelWithString: "")
    private let nameField = NSTextField()
    private let textField = NSTextField()
    private let caseBox = NSButton(checkboxWithTitle: "Groß-/Kleinschreibung beachten", target: nil, action: nil)
    private let archiveBox = NSButton(checkboxWithTitle: "Auch in Archiven", target: nil, action: nil)
    private let startButton = NSButton()
    private let table = NSTableView()
    private let status = NSTextField(labelWithString: "")

    init(root: Location) {
        self.root = root
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 540),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Suchen"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        buildContent()
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    func present(root: Location, text: String = "") {
        if search == nil {
            self.root = root
            rootLabel.stringValue = root.displayPath
        }
        if !text.isEmpty { textField.stringValue = text }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(textField)
        if !text.isEmpty, search == nil { toggleSearch() }
    }

    private func buildContent() {
        nameField.placeholderString = "z. B. *.swift;*.md (leer: alle)"
        textField.placeholderString = "Text in der Datei (leer: nur nach Namen suchen)"
        rootLabel.lineBreakMode = .byTruncatingMiddle
        rootLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        startButton.title = "Suchen"
        startButton.bezelStyle = .rounded
        startButton.target = self
        startButton.action = #selector(toggleSearch)
        startButton.keyEquivalent = "\r"

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Suchen in:"), rootLabel],
            [NSTextField(labelWithString: "Dateiname:"), nameField],
            [NSTextField(labelWithString: "Inhalt:"), textField]
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        let options = NSStackView(views: [caseBox, archiveBox, NSView(), startButton])

        for (id, title, width) in [("name", "Name", 190.0), ("path", "Ort", 270.0), ("text", "Fundstelle", 310.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(revealHit)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 11)
        status.stringValue = "Doppelklick zeigt die Datei in der aktiven Hälfte, F3 öffnet sie zum Lesen."

        let stack = NSStackView(views: [grid, options, scroll, status])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 10, right: 16)
        window?.contentView = stack
        for row in [grid, options, scroll] as [NSView] {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
    }

    @objc private func toggleSearch() {
        if let search { search.cancel(); return }
        let name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty || !textField.stringValue.isEmpty else {
            status.stringValue = "Bitte einen Dateinamen oder einen Text eingeben."
            return
        }
        hits = []
        table.reloadData()
        status.stringValue = "Suche läuft …"
        startButton.title = "Stopp"
        let search = ContentSearch(SearchQuery(
            root: root, namePattern: name, text: textField.stringValue, caseSensitive: caseBox.state == .on,
            includeArchives: archiveBox.state == .on, includeHidden: Preferences.showHidden))
        self.search = search
        inBackground({
            search.run { batch, summary in
                DispatchQueue.main.async { self.append(batch, summary) }
            }
        }) { result in
            self.search = nil
            self.startButton.title = "Suchen"
            if case .success(let summary) = result { self.showResult(summary) }
        }
    }

    private func append(_ batch: [SearchHit], _ summary: SearchSummary) {
        if !batch.isEmpty {
            hits += batch
            table.noteNumberOfRowsChanged()
        }
        if search != nil { status.stringValue = "\(summary.scanned) Dateien durchsucht, \(summary.hits) Treffer …" }
    }

    private func showResult(_ summary: SearchSummary) {
        var text = "\(summary.hits) Treffer in \(summary.scanned) durchsuchten Dateien."
        if summary.limitReached { text += " Nach \(ContentSearch.maximumHits) Treffern angehalten." }
        if summary.cancelled { text += " Suche abgebrochen." }
        if summary.skipped > 0 { text += " \(summary.skipped) übersprungen (zu groß, nur in iCloud oder nicht lesbar)." }
        status.stringValue = text
    }

    @objc private func revealHit() {
        guard hits.indices.contains(table.selectedRow) else { return }
        let hit = hits[table.selectedRow]
        onReveal(hit.container, hit.name)
    }

    private func withSelectedFile(_ use: @escaping @MainActor (URL, String) -> Void) {
        guard hits.indices.contains(table.selectedRow) else { return }
        let hit = hits[table.selectedRow]
        switch hit.container {
        case .folder(let folder):
            use(folder.appendingPathComponent(hit.name), hit.name)
        case .archive(let file, let inner, _):
            let path = (inner as NSString).appendingPathComponent(hit.name)
            inBackground({ () throws -> URL in
                let url = try ArchiveTool.extract([path], from: file, to: TemporaryStore.makeDirectory())[0]
                try? FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
                return url
            }) { result in
                switch result {
                case .success(let url): use(url, hit.name)
                case .failure(let error): Dialogs.error("Entpacken fehlgeschlagen.", error.localizedDescription)
                }
            }
        }
    }

    // Dieselben Tasten wie im Hauptfenster.
    @objc func viewFile(_ sender: Any?) { withSelectedFile { ViewerWindowController.show($0, title: $1) } }
    @objc func editFile(_ sender: Any?) { withSelectedFile { url, _ in EditorLauncher.open(url) } }
    @objc func searchFiles(_ sender: Any?) { window?.makeFirstResponder(textField) }
    @objc func closeTab(_ sender: Any?) { window?.performClose(nil) }

    func windowWillClose(_ notification: Notification) { search?.cancel() }

    func numberOfRows(in tableView: NSTableView) -> Int { hits.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier, hits.indices.contains(row) else { return nil }
        let label = tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField ?? {
            let label = NSTextField(labelWithString: "")
            label.identifier = id
            label.lineBreakMode = id.rawValue == "path" ? .byTruncatingMiddle : .byTruncatingTail
            return label
        }()
        let hit = hits[row]
        switch id.rawValue {
        case "name": label.stringValue = hit.name
        case "path": label.stringValue = hit.container.displayPath
        default: label.stringValue = hit.line.map { "\($0): \(hit.snippet)" } ?? ""
        }
        label.toolTip = id.rawValue == "text" ? hit.snippet : hit.displayPath
        return label
    }
}
