import AppKit
import CoFinderCore

/// Die Dateiliste einer Hälfte: Anzeige, Sortierung, Filter, Auswahl, Ziehen und Ablegen.
/// Sie weiß nichts von Tabs und Verlauf; darum kümmert sich `PaneViewController`.
@MainActor
final class FileListController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let outline = FileOutlineView()
    let scroll = NSScrollView()
    let columns: ColumnController

    var onSelectionChange: () -> Void = {}
    var onDrop: (_ files: [URL], _ target: Location, _ move: Bool) -> Void = { _, _, _ in }

    /// Der angezeigte Ort; bestimmt, wohin abgelegte Dateien kommen.
    var location: Location
    /// Schlüssel der aufgeklappten Ordner.
    var expanded: Set<String> = []
    /// Nur die aktive Hälfte markiert von selbst die erste Zeile.
    var selectsFirstRow = false
    var filter = "" { didSet { if filter != oldValue { rebuild(selecting: selectedKeys) } } }

    private var allNodes: [FileNode] = []
    private var nodes: [FileNode] = []
    /// Ergebnis des letzten Ordnervergleichs, je Name.
    private var marks: [String: CompareStatus] = [:]

    init(side: String, location: Location) {
        self.location = location
        columns = ColumnController(side: side, outline: outline, scroll: scroll)
        super.init()
        outline.style = .inset
        outline.rowHeight = 24
        outline.usesAlternatingRowBackgroundColors = true
        outline.allowsMultipleSelection = true
        outline.dataSource = self
        outline.delegate = self
        outline.registerForDraggedTypes([.fileURL])
        outline.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        outline.setDraggingSourceOperationMask([.copy], forLocal: false)
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    }

    // MARK: Inhalt

    var count: Int { nodes.count }

    func show(_ nodes: [FileNode], selecting keys: [String]) {
        allNodes = nodes
        rebuild(selecting: keys)
    }

    /// Leert die Liste sofort, damit Aktionen beim Tabwechsel nicht den falschen Ordner treffen.
    func clear() {
        allNodes = []
        nodes = []
        outline.reloadData()
    }

    private func rebuild(selecting keys: [String]) {
        nodes = order.sorted(filter.isEmpty ? allNodes : allNodes.filter {
            $0.name.range(of: filter, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        })
        outline.reloadData()
        restoreExpansion(nodes)
        let wanted = Set(keys)
        var rows = IndexSet()
        if !wanted.isEmpty {
            for row in 0..<outline.numberOfRows {
                if let node = outline.item(atRow: row) as? FileNode, wanted.contains(node.key) { rows.insert(row) }
            }
        }
        if rows.isEmpty, selectsFirstRow, outline.numberOfRows > 0 { rows.insert(0) }
        outline.selectRowIndexes(rows, byExtendingSelection: false)
        onSelectionChange()
    }

    private func restoreExpansion(_ items: [FileNode]) {
        for node in items where node.isBrowsable && expanded.contains(node.key) {
            outline.expandItem(node)
            restoreExpansion(node.children ?? [])
        }
    }

    private func children(of node: FileNode) -> [FileNode] {
        if let known = node.children { return known }
        guard node.isBrowsable, let location = node.directoryLocation else { return [] }
        let loaded = order.sorted((try? DirectoryLister.list(
            location, showHidden: Preferences.showHidden, details: ColumnController.wantedDetails)) ?? [])
        node.children = loaded
        return loaded
    }

    private var order: NodeOrder {
        let descriptor = outline.sortDescriptors.first
        return NodeOrder(column: descriptor?.key ?? "name", ascending: descriptor?.ascending ?? true,
                         foldersFirst: Preferences.foldersFirst)
    }

    // MARK: Auswahl

    var selectedNodes: [FileNode] {
        let selected = outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? FileNode }
        // Liegt ein Objekt in einem ebenfalls markierten Ordner, zählt nur der Ordner.
        let folders = selected.filter(\.isDirectory).map { $0.key + "/" }
        return selected.filter { node in !folders.contains { node.key.hasPrefix($0) } }
    }

    var selectedKeys: [String] { selectedNodes.map(\.key) }

    func focus() {
        outline.window?.makeFirstResponder(outline)
        if outline.selectedRow < 0, outline.numberOfRows > 0 {
            outline.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }

    /// Einzelne Datei mit diesem Namen auf der obersten Ebene.
    func file(named name: String) -> FileNode? {
        allNodes.first { !$0.isDirectory && FolderComparer.key($0.name) == FolderComparer.key(name) }
    }

    // MARK: Ordnervergleich

    /// Färbt die Einträge nach dem Ergebnis und wählt alle Abweichungen aus.
    func showComparison(_ result: [String: CompareStatus]) {
        marks = result
        let differing = allNodes.filter { node in
            guard let status = result[FolderComparer.key(node.name)] else { return false }
            return status != .same
        }
        rebuild(selecting: differing.map(\.key))
        if differing.isEmpty { outline.deselectAll(nil) }
    }

    func clearComparison() { marks = [:] }

    private func mark(for node: FileNode) -> CompareStatus? {
        guard !marks.isEmpty, node.container == location else { return nil }
        return marks[FolderComparer.key(node.name)]
    }

    // MARK: Datenquelle

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? FileNode else { return nodes.count }
        return children(of: node).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? FileNode else { return nodes[index] }
        return children(of: node)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? FileNode)?.isBrowsable ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FileNode, let id = tableColumn?.identifier else { return nil }
        let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? FileCellView ?? FileCellView(id)
        cell.show(node, mark: mark(for: node))
        return cell
    }

    func outlineView(_ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any) -> String? {
        tableColumn?.identifier.rawValue == "name" ? (item as? FileNode)?.name : nil
    }

    func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        let order = self.order
        func resort(_ items: [FileNode]) {
            for node in items {
                guard let children = node.children else { continue }
                node.children = order.sorted(children)
                resort(children)
            }
        }
        resort(allNodes)
        rebuild(selecting: selectedKeys)
    }

    /// Der Name bleibt immer die erste Spalte.
    func outlineView(_ outlineView: NSOutlineView, shouldReorderColumn columnIndex: Int, toColumn newColumnIndex: Int) -> Bool {
        columnIndex != 0 && newColumnIndex != 0
    }

    func outlineViewSelectionDidChange(_ notification: Notification) { onSelectionChange() }

    func outlineViewItemDidExpand(_ notification: Notification) {
        if let node = notification.userInfo?["NSObject"] as? FileNode { expanded.insert(node.key) }
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        if let node = notification.userInfo?["NSObject"] as? FileNode { expanded.remove(node.key) }
    }

    // MARK: Ziehen und Ablegen

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        (item as? FileNode)?.url as NSURL?
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        let folder = (item as? FileNode).flatMap { $0.isBrowsable ? $0 : nil }
        guard let target = dropFolder(for: folder) else { return [] }
        outlineView.setDropItem(folder, dropChildIndex: NSOutlineViewDropOnItemIndex)
        let sources = info.draggingPasteboard.fileURLs
        guard let first = sources.first else { return [] }
        let allowed = info.draggingSourceOperationMask
        if allowed.contains(.move), Self.volume(of: first) == Self.volume(of: target) {
            // Im selben Ordner gibt es nichts zu bewegen.
            let stays = sources.allSatisfy { FileTransfer.isSame($0.deletingLastPathComponent(), target) }
            return stays ? [] : .move
        }
        return allowed.contains(.copy) ? .copy : []
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        let urls = info.draggingPasteboard.fileURLs
        guard let target = dropFolder(for: item as? FileNode), !urls.isEmpty else { return false }
        let allowed = info.draggingSourceOperationMask
        let move = allowed.contains(.move) && Self.volume(of: urls[0]) == Self.volume(of: target)
        // Erst den Ziehvorgang abschließen, dann nachfragen und kopieren.
        DispatchQueue.main.async { self.onDrop(urls, .at(target), move) }
        return true
    }

    private func dropFolder(for node: FileNode?) -> URL? {
        node == nil ? location.folderURL : node?.url
    }

    private static func volume(of url: URL) -> String? {
        (try? url.resourceValues(forKeys: [.volumeURLKey]))?.volume?.path
    }
}

extension NSPasteboard {
    var fileURLs: [URL] {
        readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}
