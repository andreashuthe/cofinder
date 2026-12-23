import AppKit
import CoFinderCore

/// Beide Hälften nebeneinander, darunter die Funktionstasten.
@MainActor
private final class PanesViewController: NSViewController {
    private let split = NSSplitViewController()
    private let panes: [PaneViewController]
    private var appliedWidth: CGFloat = 0

    init(_ panes: [PaneViewController]) {
        self.panes = panes
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 940, height: 640))
        for pane in panes {
            let item = NSSplitViewItem(viewController: pane)
            item.minimumThickness = 300
            split.addSplitViewItem(item)
        }
        addChild(split)
        NotificationCenter.default.addObserver(self, selector: #selector(dividerMoved),
                                               name: NSSplitView.didResizeSubviewsNotification, object: split.splitView)

        let entries: [(String, Selector)] = [
            ("F3 Ansehen", #selector(MainWindowController.viewFile(_:))),
            ("F4 Öffnen", #selector(MainWindowController.editFile(_:))),
            ("F5 Kopieren", #selector(MainWindowController.copyFiles(_:))),
            ("F6 Bewegen", #selector(MainWindowController.moveFiles(_:))),
            ("F7 Neuer Ordner", #selector(MainWindowController.newFolder(_:))),
            ("F8 Papierkorb", #selector(MainWindowController.trashFiles(_:)))
        ]
        let bar = NSStackView(views: entries.map { title, action in
            let button = NSButton(title: title, target: nil, action: action)
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11)
            button.refusesFirstResponder = true
            button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return button
        })
        bar.distribution = .fillEqually
        bar.setHuggingPriority(.defaultHigh, for: .vertical)
        bar.spacing = 6
        bar.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 7, right: 10)

        let line = NSBox()
        line.boxType = .separator
        for part in [split.view, line, bar] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
            part.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
            part.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            split.view.topAnchor.constraint(equalTo: view.topAnchor),
            split.view.bottomAnchor.constraint(equalTo: line.topAnchor),
            line.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        // Bei jeder neuen Breite anwenden: Das Fenster bekommt seine endgültige Größe erst nach dem ersten Layout.
        let width = split.splitView.bounds.width
        guard width > 0, abs(width - appliedWidth) > 0.5 else { return }
        appliedWidth = width
        let usable = width - split.splitView.dividerThickness
        split.splitView.setPosition((usable * CGFloat(Preferences.paneFraction)).rounded(), ofDividerAt: 0)
    }

    /// Merkt sich die Aufteilung nur, wenn die Trennlinie mit der Maus verschoben wurde,
    /// nicht bei Größenänderungen des Fensters oder der Seitenleiste.
    @objc private func dividerMoved() {
        let splitView = split.splitView
        guard NSApp.currentEvent?.type == .leftMouseDragged, !splitView.inLiveResize,
              abs(splitView.bounds.width - appliedWidth) <= 0.5,
              let leftPane = splitView.arrangedSubviews.first else { return }
        let usable = splitView.bounds.width - splitView.dividerThickness
        guard usable > 0 else { return }
        let fraction = Double(leftPane.frame.width / usable)
        // Rundungen beim Anwenden sollen den gemerkten Wert nicht wandern lassen.
        if abs(fraction - Preferences.paneFraction) * Double(usable) > 1.5 { Preferences.paneFraction = fraction }
    }
}

@MainActor
final class MainWindowController: NSWindowController, NSToolbarDelegate, NSMenuItemValidation, NSSearchFieldDelegate {
    private let left: PaneViewController
    private let right: PaneViewController
    private let sidebar = SidebarViewController()
    private var active: PaneViewController
    private var passive: PaneViewController { active === left ? right : left }
    private var searchWindow: SearchWindowController?
    private weak var searchField: NSSearchField?
    private var comparison: CompareToken?

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        left = PaneViewController(side: "left", start: Preferences.lastFolder("left") ?? home)
        right = PaneViewController(side: "right", start: Preferences.lastFolder("right") ?? home)
        active = left

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1220, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)

        let split = NSSplitViewController()
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 160
        sidebarItem.maximumThickness = 280
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(NSSplitViewItem(viewController: PanesViewController([left, right])))
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1220, height: 720))
        window.minSize = NSSize(width: 800, height: 420)
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        let toolbar = NSToolbar(identifier: "main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.center()
        window.setFrameAutosaveName("main")

        for pane in [left, right] {
            pane.onActivate = { [weak self] in self?.activate($0) }
            pane.onSwitchPane = { [weak self] in self?.passive.focus() }
            pane.onLocationChange = { [weak self] pane in
                pane.filter = ""
                guard let self, pane === self.active else { return }
                self.searchField?.stringValue = ""
                self.locationChanged()
            }
        }
        sidebar.onOpen = { [weak self] target in
            self?.active.navigate(to: target)
            self?.active.focus()
        }
        activate(left)
        left.focus()
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    private func activate(_ pane: PaneViewController) {
        active = pane
        left.isActive = pane === left
        right.isActive = pane === right
        searchField?.stringValue = pane.filter
        locationChanged()
    }

    private func locationChanged() {
        window?.title = active.location.title
        sidebar.highlight(active.location)
    }

    // MARK: Ansehen und Öffnen

    @objc func viewFile(_ sender: Any?) { active.viewSelection() }
    @objc func editFile(_ sender: Any?) { active.editSelection() }
    @objc func openSelection(_ sender: Any?) { active.openSelection() }
    @objc func revealInFinder(_ sender: Any?) {
        let urls = active.selectedNodes.compactMap(\.url)
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
    }

    /// Kopiert die Pfade der Auswahl, je einen pro Zeile. Ohne Auswahl gilt der aktuelle Ordner.
    @objc func copyPath(_ sender: Any?) {
        let paths = active.selectedNodes.map { $0.url?.path ?? $0.key }
        let text = paths.isEmpty ? active.location.displayPath : paths.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Dateioperationen

    @objc func copyFiles(_ sender: Any?) { transfer(move: false) }
    @objc func moveFiles(_ sender: Any?) { transfer(move: true) }

    private func describe(_ nodes: [FileNode]) -> String {
        nodes.count == 1 ? "„\(nodes[0].name)“" : "\(nodes.count) Objekte"
    }

    private func transfer(move: Bool) {
        let nodes = active.selectedNodes
        guard !nodes.isEmpty else { return }
        guard let target = passive.location.folderURL else {
            Dialogs.error("Archive sind schreibgeschützt.", "Wähle in der anderen Hälfte einen normalen Ordner als Ziel.")
            return
        }
        let fromArchive = nodes.contains { $0.url == nil }
        if move, fromArchive {
            Dialogs.error("Archive sind schreibgeschützt.", "Mit F5 kannst du die Dateien herauskopieren.")
            return
        }
        guard Dialogs.confirm("\(describe(nodes)) \(move ? "bewegen" : "kopieren")?", "Ziel: \(target.path)",
                              button: move ? "Bewegen" : "Kopieren") else { return }
        let window = self.window
        active.materialize(nodes, readOnly: false) { urls in
            // Entpackte Kopien liegen im Zwischenspeicher und können direkt bewegt werden.
            TransferController.start(urls, to: target, move: move || fromArchive, window: window)
        }
    }

    @objc func newFolder(_ sender: Any?) {
        guard let folder = active.location.folderURL else { return }
        guard let name = Dialogs.fileName("Neuer Ordner", value: "Neuer Ordner", button: "Anlegen") else { return }
        do {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: false)
            active.navigate(to: active.location, selecting: name)
        } catch {
            Dialogs.error("Der Ordner konnte nicht angelegt werden.", error.localizedDescription)
        }
    }

    @objc func renameFile(_ sender: Any?) {
        let nodes = active.selectedNodes
        guard nodes.count == 1, let url = nodes[0].url else { return }
        guard let name = Dialogs.fileName("Umbenennen", value: nodes[0].name, button: "Umbenennen"), name != nodes[0].name else { return }
        do {
            try FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(name))
            active.refreshNow()
        } catch {
            Dialogs.error("Umbenennen fehlgeschlagen.", error.localizedDescription)
        }
    }

    @objc func trashFiles(_ sender: Any?) {
        let nodes = active.selectedNodes
        let urls = nodes.compactMap(\.url)
        guard !urls.isEmpty, urls.count == nodes.count else { return }
        guard Dialogs.confirm("\(describe(nodes)) in den Papierkorb legen?", "", button: "In den Papierkorb") else { return }
        NSWorkspace.shared.recycle(urls) { _, error in
            let message = error?.localizedDescription
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .filesChanged, object: nil)
                if let message { Dialogs.error("Nicht alles konnte in den Papierkorb gelegt werden.", message) }
            }
        }
    }

    // MARK: Vergleichen

    /// Zwei markierte Dateien der aktiven Hälfte, sonst je eine pro Hälfte. Ist drüben keine
    /// einzelne Datei markiert, gilt die mit demselben Namen.
    private func comparisonPair() -> (FileNode, FileNode)? {
        let own = active.selectedNodes
        guard !own.isEmpty, own.count <= 2, own.allSatisfy({ !$0.isDirectory }) else { return nil }
        if own.count == 2 { return (own[0], own[1]) }
        let others = passive.selectedNodes
        let marked = others.count == 1 && !others[0].isDirectory ? others[0] : nil
        guard let other = marked ?? passive.file(named: own[0].name) else { return nil }
        return active === left ? (own[0], other) : (other, own[0])
    }

    @objc func compareFiles(_ sender: Any?) {
        guard let (first, second) = comparisonPair() else {
            Dialogs.error("Bitte zwei Dateien auswählen.",
                          "Markiere in jeder Hälfte eine Datei oder zwei Dateien in derselben Hälfte.")
            return
        }
        active.materialize([first]) { firstURLs in
            self.active.materialize([second]) { secondURLs in
                guard let a = firstURLs.first, let b = secondURLs.first else { return }
                CompareWindowController.show(a, b, titles: (first.key, second.key))
            }
        }
    }

    @objc func compareFolders(_ sender: Any?) {
        if let comparison { comparison.cancel(); return }
        let token = CompareToken()
        comparison = token
        let leftLocation = left.location, rightLocation = right.location
        let includeHidden = Preferences.showHidden
        window?.subtitle = "Ordner werden verglichen … (⇧F2 bricht ab)"
        inBackground({
            try FolderComparer.compare(leftLocation, rightLocation, includeHidden: includeHidden, token: token)
        }) { result in
            self.comparison = nil
            self.window?.subtitle = ""
            switch result {
            case .success(let found):
                guard self.left.location == leftLocation, self.right.location == rightLocation else { return }
                self.left.showComparison(found.left)
                self.right.showComparison(found.right)
                self.report(found, includeHidden: includeHidden)
            case .failure(let error):
                if error is CancellationError { return }
                Dialogs.error("Der Ordnervergleich ist fehlgeschlagen.", error.localizedDescription)
            }
        }
    }

    private func report(_ found: FolderComparison, includeHidden: Bool) {
        func count(_ side: [String: CompareStatus], _ status: CompareStatus) -> Int {
            side.values.filter { $0 == status }.count
        }
        let unknown = count(found.left, .unknown)
        let differences = count(found.left, .different) + count(found.left, .onlyHere) + count(found.right, .onlyHere)
        var lines = [
            "Nur links: \(count(found.left, .onlyHere)) (grün)",
            "Nur rechts: \(count(found.right, .onlyHere)) (grün)",
            "Verschieden: \(count(found.left, .different)) (orange)",
            "Gleich: \(count(found.left, .same))"
        ]
        if unknown > 0 { lines.append("Nicht vergleichbar: \(unknown) (rot)") }
        if !includeHidden { lines.append("Unsichtbare Dateien wurden nicht verglichen.") }
        let alert = NSAlert()
        alert.messageText = differences + unknown == 0 ? "Beide Ordner haben denselben Inhalt." : "Die Ordner unterscheiden sich."
        alert.informativeText = lines.joined(separator: "\n")
        alert.runModal()
        active.focus()
    }

    // MARK: Navigation und Darstellung

    @objc func newTab(_ sender: Any?) { active.newTab() }
    @objc func closeTab(_ sender: Any?) { if !active.closeCurrentTab() { window?.performClose(nil) } }
    @objc func goBack(_ sender: Any?) { active.goBack() }
    @objc func goForward(_ sender: Any?) { active.goForward() }
    @objc func goUp(_ sender: Any?) { active.goUp() }
    @objc func refresh(_ sender: Any?) { left.refreshNow(); right.refreshNow() }
    @objc func mirrorLocation(_ sender: Any?) { passive.navigate(to: active.location) }

    @objc func goToFolder(_ sender: Any?) {
        guard let input = Dialogs.text("Gehe zum Ordner", value: active.location.folderURL?.path ?? "", button: "Öffnen") else { return }
        active.navigate(to: .at(URL(fileURLWithPath: (input as NSString).expandingTildeInPath)))
    }

    @objc func addFavorite(_ sender: Any?) {
        let selected = active.selectedNodes.first { $0.isBrowsable }?.url
        guard let url = selected ?? active.location.folderURL, !Preferences.favorites.contains(url.path) else { return }
        Preferences.favorites.append(url.path)
        NotificationCenter.default.post(name: .favoritesChanged, object: nil)
    }

    @objc func toggleHidden(_ sender: Any?) {
        Preferences.showHidden.toggle()
        NotificationCenter.default.post(name: .viewOptionsChanged, object: nil)
    }

    @objc func toggleFoldersFirst(_ sender: Any?) {
        Preferences.foldersFirst.toggle()
        NotificationCenter.default.post(name: .viewOptionsChanged, object: nil)
    }

    @objc func searchFiles(_ sender: Any?) { openSearch(text: "") }

    private func openSearch(text: String) {
        let controller = searchWindow ?? SearchWindowController(root: active.location)
        searchWindow = controller
        controller.onReveal = { [weak self] target, name in
            guard let self else { return }
            self.active.navigate(to: target, selecting: name)
            self.window?.makeKeyAndOrderFront(nil)
            self.active.focus()
        }
        controller.present(root: active.location, text: text)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let nodes = active.selectedNodes
        let isFolder = !active.location.isArchive
        switch item.action {
        case #selector(toggleHidden(_:)):
            item.state = Preferences.showHidden ? .on : .off
            return true
        case #selector(toggleFoldersFirst(_:)):
            item.state = Preferences.foldersFirst ? .on : .off
            return true
        case #selector(viewFile(_:)), #selector(editFile(_:)), #selector(openSelection(_:)), #selector(copyFiles(_:)):
            return !nodes.isEmpty
        case #selector(compareFiles(_:)):
            return comparisonPair() != nil
        case #selector(compareFolders(_:)):
            item.title = comparison == nil ? "Ordner vergleichen" : "Ordnervergleich abbrechen"
            return true
        case #selector(moveFiles(_:)), #selector(trashFiles(_:)), #selector(revealInFinder(_:)):
            return isFolder && !nodes.isEmpty
        case #selector(renameFile(_:)):
            return isFolder && nodes.count == 1
        case #selector(newFolder(_:)), #selector(addFavorite(_:)):
            return isFolder
        default:
            return true
        }
    }

    // MARK: Symbolleiste

    private static let newFolderID = NSToolbarItem.Identifier("newFolder")
    private static let trashID = NSToolbarItem.Identifier("trash")
    private static let viewID = NSToolbarItem.Identifier("view")
    private static let searchID = NSToolbarItem.Identifier("search")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, Self.viewID, Self.newFolderID, Self.trashID, Self.searchID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case Self.searchID:
            let item = NSSearchToolbarItem(itemIdentifier: id)
            item.searchField.placeholderString = "Filtern, ⏎ sucht im Inhalt"
            item.searchField.delegate = self
            item.searchField.target = self
            item.searchField.action = #selector(filterChanged(_:))
            item.searchField.sendsSearchStringImmediately = true
            searchField = item.searchField
            return item
        case Self.viewID: return button(id, "eye", "Ansehen (F3)", #selector(viewFile(_:)))
        case Self.newFolderID: return button(id, "folder.badge.plus", "Neuer Ordner (F7)", #selector(newFolder(_:)))
        case Self.trashID: return button(id, "trash", "In den Papierkorb (F8)", #selector(trashFiles(_:)))
        default: return nil
        }
    }

    private func button(_ id: NSToolbarItem.Identifier, _ symbol: String, _ label: String, _ action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.label = label
        item.toolTip = label
        item.isBordered = true
        item.target = self
        item.action = action
        return item
    }

    @objc private func filterChanged(_ sender: NSSearchField) { active.filter = sender.stringValue }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)), !textView.string.isEmpty else { return false }
        let text = textView.string
        searchField?.stringValue = ""
        active.filter = ""
        openSearch(text: text)
        return true
    }
}
