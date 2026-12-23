import AppKit
import CoFinderCore

/// Eine Hälfte des Fensters. Verbindet Tabs, Dateiliste, Kopfzeile und Pfadleiste
/// und lädt den Inhalt des aktuellen Orts.
@MainActor
final class PaneViewController: NSViewController {
    var onActivate: (PaneViewController) -> Void = { _ in }
    var onSwitchPane: () -> Void = {}
    var onLocationChange: (PaneViewController) -> Void = { _ in }

    private let side: String
    private var tabs: TabList
    private let list: FileListController
    private let header = PaneHeaderView()
    private let tabBar = TabBarView()
    private let pathControl = LocationPathControl()
    private let statusLabel = NSTextField(labelWithString: "")

    /// Zählt Ladevorgänge, damit überholte Ergebnisse verworfen werden.
    private var generation = 0
    private var watcher: DirectoryWatcher?
    private var locationNote = ""

    var location: Location { tabs.current.location }
    var selectedNodes: [FileNode] { list.selectedNodes }

    var filter: String {
        get { list.filter }
        set { list.filter = newValue }
    }

    var isActive = false {
        didSet {
            header.isActive = isActive
            list.selectsFirstRow = isActive
        }
    }

    init(side: String, start: URL) {
        self.side = side
        tabs = TabList(start: .at(start))
        list = FileListController(side: side, location: .at(start))
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    // MARK: Aufbau

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 600))
        connect()
        tabBar.isHidden = true
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .center
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let rows: [NSView] = [header, tabBar, list.scroll, pathControl, statusLabel]
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.spacing = 3
        stack.alignment = .leading
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4)
        ])
        for row in rows { row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    }

    private func connect() {
        header.onBack = { [weak self] in self?.goBack() }
        header.onForward = { [weak self] in self?.goForward() }
        tabBar.onSelect = { [weak self] index in self?.changeTabs { $0.select(index) } }
        tabBar.onClose = { [weak self] index in self?.changeTabs { $0.close(at: index) } }
        pathControl.onSelect = { [weak self] in self?.navigate(to: $0) }
        list.onSelectionChange = { [weak self] in self?.updateStatus() }
        list.onDrop = { [weak self] files, target, move in self?.receive(files, into: target, move: move) }

        let outline = list.outline
        outline.menu = Self.contextMenu()
        outline.target = self
        outline.doubleAction = #selector(doubleClicked)
        outline.onActivate = { [weak self] in
            guard let self else { return }
            self.onActivate(self)
        }
        outline.onOpen = { [weak self] in self?.openSelection() }
        outline.onUp = { [weak self] in self?.goUp() }
        outline.onView = { [weak self] in self?.viewSelection() }
        outline.onSwitchPane = { [weak self] in self?.onSwitchPane() }
        outline.onCopy = { [weak self] in self?.copyToPasteboard() }
        outline.onPaste = { [weak self] in self?.pasteFromPasteboard() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(filesChanged), name: .filesChanged, object: nil)
        center.addObserver(self, selector: #selector(viewOptionsChanged), name: .viewOptionsChanged, object: nil)
        center.addObserver(self, selector: #selector(refreshNow), name: NSApplication.didBecomeActiveNotification, object: nil)
        locationChanged()
        refreshNow()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        list.columns.layoutIfNeeded()
    }

    private static func contextMenu() -> NSMenu {
        let menu = NSMenu()
        let groups: [[(String, Selector)]] = [
            [("Öffnen", #selector(MainWindowController.openSelection(_:))),
             ("Ansehen", #selector(MainWindowController.viewFile(_:))),
             ("Öffnen mit festgelegtem Programm", #selector(MainWindowController.editFile(_:))),
             ("Dateien vergleichen", #selector(MainWindowController.compareFiles(_:)))],
            [("In andere Hälfte kopieren …", #selector(MainWindowController.copyFiles(_:))),
             ("In andere Hälfte bewegen …", #selector(MainWindowController.moveFiles(_:))),
             ("Umbenennen …", #selector(MainWindowController.renameFile(_:))),
             ("In den Papierkorb legen …", #selector(MainWindowController.trashFiles(_:)))],
            [("Dateipfad kopieren", #selector(MainWindowController.copyPath(_:))),
             ("Im Finder zeigen", #selector(MainWindowController.revealInFinder(_:)))]
        ]
        for (index, group) in groups.enumerated() {
            if index > 0 { menu.addItem(.separator()) }
            for (title, action) in group { menu.addItem(NSMenuItem(title: title, action: action, keyEquivalent: "")) }
        }
        return menu
    }

    // MARK: Laden

    private func load(_ target: Location, selecting keys: [String], then finish: @escaping @MainActor (Bool) -> Void = { _ in }) {
        generation += 1
        let current = generation
        let showHidden = Preferences.showHidden
        let details = ColumnController.wantedDetails
        inBackground({ try DirectoryLister.list(target, showHidden: showHidden, details: details) }) { result in
            guard current == self.generation else { return }
            switch result {
            case .success(let nodes):
                finish(true)
                self.updateLocationNote()
                self.list.show(nodes, selecting: keys)
            case .failure(let error):
                finish(false)
                self.showLoadError(error, at: target)
            }
        }
    }

    private func showLoadError(_ error: Error, at target: Location) {
        guard target == location else {
            Dialogs.error("„\(target.title)“ kann nicht geöffnet werden.", error.localizedDescription)
            return
        }
        if let folder = target.folderURL, !FileManager.default.fileExists(atPath: folder.path),
           let parent = target.parent?.location {
            navigate(to: parent)   // Der Ordner wurde gelöscht oder das Volume ausgeworfen.
        } else {
            statusLabel.stringValue = error.localizedDescription
        }
    }

    @objc func refreshNow() { load(location, selecting: list.selectedKeys) }

    private func scheduleRefresh() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(refreshNow), object: nil)
        perform(#selector(refreshNow), with: nil, afterDelay: 0.3)
    }

    /// Nach eigenen Dateioperationen stimmt ein früherer Ordnervergleich nicht mehr.
    @objc private func filesChanged() {
        list.clearComparison()
        refreshNow()
    }

    @objc private func viewOptionsChanged() {
        list.columns.apply()
        refreshNow()
    }

    // MARK: Navigation

    func navigate(to target: Location, selecting childName: String? = nil) {
        navigate(to: target, selecting: childName, step: .new)
    }

    private func navigate(to target: Location, selecting childName: String? = nil, step: HistoryStep) {
        let keys = childName.map { [(target.displayPath as NSString).appendingPathComponent($0)] } ?? []
        // Ein Tabwechsel verwirft den Ladevorgang, `tabs.current` ist hier also noch derselbe Tab.
        load(target, selecting: keys) { success in
            guard success else { return }
            self.tabs.current.move(to: target, step)
            self.locationChanged()
        }
    }

    func goBack() {
        if let target = tabs.current.back.last { navigate(to: target, step: .back) }
    }

    func goForward() {
        if let target = tabs.current.forward.last { navigate(to: target, step: .forward) }
    }

    func goUp() {
        if let parent = location.parent { navigate(to: parent.location, selecting: parent.childName) }
    }

    private func locationChanged() {
        list.location = location
        list.clearComparison()
        header.show(tabs.current)
        tabBar.update(titles: tabs.tabs.map(\.location.title), selected: tabs.index)
        pathControl.show(location)
        watcher = nil
        if let url = location.folderURL {
            Preferences.setLastFolder(url, side)
            watcher = DirectoryWatcher(url) { [weak self] in self?.scheduleRefresh() }
        }
        onLocationChange(self)
    }

    // MARK: Statuszeile

    private func updateStatus() {
        let selected = list.selectedNodes
        var text = "\(list.count) \(list.count == 1 ? "Objekt" : "Objekte")"
        if !selected.isEmpty {
            text = "\(selected.count) von \(list.count) ausgewählt"
            let bytes = selected.compactMap(\.size).reduce(0, +)
            if bytes > 0 { text += ", " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        }
        statusLabel.stringValue = text + locationNote
    }

    /// Freier Platz oder Archivhinweis. Nur beim Laden ermittelt, nicht bei jeder Auswahl.
    private func updateLocationNote() {
        locationNote = ""
        guard let url = location.folderURL else { locationNote = ", Archiv (nur lesen)"; return }
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let free = values?.volumeAvailableCapacityForImportantUsage, free > 0 {
            locationNote = ", " + ByteCountFormatter.string(fromByteCount: free, countStyle: .file) + " verfügbar"
        }
    }

    // MARK: Tabs

    func newTab() { changeTabs { $0.openNew() } }

    /// `false`, wenn nur noch ein Tab übrig ist.
    func closeCurrentTab() -> Bool {
        guard tabs.tabs.count > 1 else { return false }
        let index = tabs.index
        changeTabs { $0.close(at: index) }
        return true
    }

    private func changeTabs(_ change: (inout TabList) -> Void) {
        tabs.current.expanded = list.expanded
        change(&tabs)
        list.expanded = tabs.current.expanded
        list.clear()
        locationChanged()
        load(location, selecting: [])
        focus()
    }

    // MARK: Zugriff auf die Liste

    func focus() { list.focus() }
    func file(named name: String) -> FileNode? { list.file(named: name) }
    func showComparison(_ result: [String: CompareStatus]) { list.showComparison(result) }

    // MARK: Öffnen und Ansehen

    @objc private func doubleClicked() {
        if list.outline.clickedRow >= 0 { openSelection() }
    }

    /// Liefert echte Dateien; Archiveinträge werden als schreibgeschützte Kopie entpackt.
    func materialize(_ nodes: [FileNode], readOnly: Bool = true, then use: @escaping @MainActor ([URL]) -> Void) {
        guard nodes.contains(where: { $0.archivePath != nil }) else { use(nodes.compactMap(\.url)); return }
        statusLabel.stringValue = "Wird entpackt …"
        inBackground({ try FileNode.files(for: nodes, readOnly: readOnly) }) { result in
            self.updateStatus()
            switch result {
            case .success(let urls): use(urls)
            case .failure(let error): Dialogs.error("Entpacken fehlgeschlagen.", error.localizedDescription)
            }
        }
    }

    func openSelection() {
        let selected = selectedNodes
        if selected.count == 1, let node = selected.first {
            if node.isBrowsable, let target = node.directoryLocation { navigate(to: target); return }
            if !node.isDirectory, ArchiveType.isArchive(node.name) {
                materialize([node]) { urls in
                    guard let file = urls.first else { return }
                    self.navigate(to: .archive(file: file, inner: "", origin: node.container))
                }
                return
            }
        }
        materialize(selected) { urls in urls.forEach { NSWorkspace.shared.open($0) } }
    }

    func viewSelection() {
        guard let node = selectedNodes.first else { return }
        materialize([node]) { urls in
            if let url = urls.first { ViewerWindowController.show(url, title: node.name) }
        }
    }

    func editSelection() {
        materialize(selectedNodes) { urls in urls.forEach(EditorLauncher.open) }
    }

    // MARK: Zwischenablage und Ablegen

    private func copyToPasteboard() {
        let nodes = selectedNodes
        guard !nodes.isEmpty else { return }
        materialize(nodes, readOnly: false) { urls in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
        }
    }

    private func pasteFromPasteboard() {
        receive(NSPasteboard.general.fileURLs, into: location, move: false)
    }

    private func receive(_ urls: [URL], into target: Location, move: Bool) {
        guard !urls.isEmpty else { return }
        guard let folder = target.folderURL else {
            Dialogs.error("Archive sind schreibgeschützt.", "CoFinder kann Dateien nur aus Archiven herauskopieren.")
            return
        }
        TransferController.start(urls, to: folder, move: move, window: view.window)
    }
}
