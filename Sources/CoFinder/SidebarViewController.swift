import AppKit
import CoFinderCore

private final class SidebarItem {
    let title: String
    let url: URL?
    let symbol: String
    let isCustom: Bool
    var children: [SidebarItem]

    init(_ title: String, url: URL? = nil, symbol: String = "folder", isCustom: Bool = false, children: [SidebarItem] = []) {
        self.title = title
        self.url = url
        self.symbol = symbol
        self.isCustom = isCustom
        self.children = children
    }
}

@MainActor
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var onOpen: (Location) -> Void = { _ in }
    private let outline = NSOutlineView()
    private var groups: [SidebarItem] = []

    override func loadView() {
        let column = NSTableColumn(identifier: .init("item"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .default
        outline.floatsGroupRows = false
        outline.indentationPerLevel = 0
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.action = #selector(clicked)
        outline.refusesFirstResponder = true
        let menu = NSMenu()
        let remove = NSMenuItem(title: "Aus der Seitenleiste entfernen", action: #selector(removeFavorite(_:)), keyEquivalent: "")
        remove.target = self
        menu.addItem(remove)
        outline.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        view = scroll
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(rebuild), name: NSWorkspace.didMountNotification, object: nil)
        center.addObserver(self, selector: #selector(rebuild), name: NSWorkspace.didUnmountNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild), name: .favoritesChanged, object: nil)
        rebuild()
    }

    @objc private func rebuild() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        func entry(_ url: URL, _ symbol: String) -> SidebarItem {
            SidebarItem(FileManager.default.displayName(atPath: url.path), url: url, symbol: symbol)
        }
        var favorites = [
            entry(URL(fileURLWithPath: "/Applications"), "square.grid.2x2"),
            entry(home.appendingPathComponent("Desktop"), "menubar.dock.rectangle"),
            entry(home.appendingPathComponent("Documents"), "doc"),
            entry(home.appendingPathComponent("Downloads"), "arrow.down.circle"),
            entry(home.appendingPathComponent("Pictures"), "photo"),
            entry(home.appendingPathComponent("Music"), "music.note"),
            entry(home.appendingPathComponent("Movies"), "film"),
            entry(home, "house")
        ]
        favorites += Preferences.favorites.map { path in
            let url = URL(fileURLWithPath: path)
            return SidebarItem(url.lastPathComponent, url: url, isCustom: true)
        }

        var places: [SidebarItem] = []
        let cloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if FileManager.default.fileExists(atPath: cloud.path) {
            places.append(SidebarItem("iCloud Drive", url: cloud, symbol: "icloud"))
        }
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        places += volumes.map { entry($0, $0.path == "/" ? "internaldrive" : "externaldrive") }

        groups = [SidebarItem("Favoriten", children: favorites), SidebarItem("Orte", children: places)]
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
    }

    /// Markiert den Eintrag, der zum aktiven Ordner passt.
    func highlight(_ location: Location) {
        guard isViewLoaded else { return }
        let path = location.folderURL?.path
        for row in 0..<outline.numberOfRows {
            if let url = (outline.item(atRow: row) as? SidebarItem)?.url, url.path == path {
                outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                return
            }
        }
        outline.deselectAll(nil)
    }

    @objc private func clicked() {
        guard let item = outline.item(atRow: outline.clickedRow) as? SidebarItem, let url = item.url else { return }
        onOpen(.at(url))
    }

    @objc private func removeFavorite(_ sender: Any?) {
        guard let item = outline.item(atRow: outline.clickedRow) as? SidebarItem, item.isCustom, let url = item.url else { return }
        Preferences.favorites.removeAll { $0 == url.path }
        rebuild()
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? SidebarItem)?.children.count ?? groups.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? SidebarItem)?.children[index] ?? groups[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { isGroup(item) }
    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { isGroup(item) }
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { !isGroup(item) }

    private func isGroup(_ item: Any) -> Bool { (item as? SidebarItem)?.url == nil }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let item = item as? SidebarItem else { return nil }
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: item.title)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        var leading = label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2)
        if item.url != nil {
            let image = NSImageView(image: NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil) ?? NSImage())
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 20)
            ])
            leading = label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6)
        }
        NSLayoutConstraint.activate([
            leading,
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}
