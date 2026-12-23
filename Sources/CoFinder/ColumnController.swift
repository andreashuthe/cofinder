import AppKit
import CoFinderCore

/// Eine Spalte der Dateiliste, die sich ein- und ausblenden lässt.
struct ListColumn {
    let id: String
    let title: String
    let width: CGFloat
    let ascending: Bool

    static let all = [
        ListColumn(id: "date", title: "Änderungsdatum", width: 114, ascending: false),
        ListColumn(id: "created", title: "Erstellungsdatum", width: 114, ascending: false),
        ListColumn(id: "opened", title: "Zuletzt geöffnet", width: 114, ascending: false),
        ListColumn(id: "added", title: "Hinzugefügt am", width: 114, ascending: false),
        ListColumn(id: "size", title: "Größe", width: 64, ascending: false),
        ListColumn(id: "kind", title: "Art", width: 84, ascending: true),
        ListColumn(id: "version", title: "Version", width: 60, ascending: true),
        ListColumn(id: "comments", title: "Kommentare", width: 130, ascending: true),
        ListColumn(id: "tags", title: "Tags", width: 100, ascending: true)
    ]
}

/// Auswahl, Reihenfolge und Breite der Spalten einer Hälfte.
@MainActor
final class ColumnController: NSObject, NSMenuDelegate {
    private let side: String
    private let outline: NSOutlineView
    private let scroll: NSScrollView
    private var laidOutWidth: CGFloat = 0
    /// Verhindert, dass eigene Änderungen als Wunsch des Nutzers gespeichert werden.
    private var isAdjusting = false

    init(side: String, outline: NSOutlineView, scroll: NSScrollView) {
        self.side = side
        self.outline = outline
        self.scroll = scroll
        super.init()
        outline.columnAutoresizingStyle = .noColumnAutoresizing
        outline.intercellSpacing = NSSize(width: 8, height: 0)
        outline.autoresizesOutlineColumn = false
        let name = makeColumn("name", "Name", width: 230, ascending: true)
        outline.addTableColumn(name)
        outline.outlineTableColumn = name
        apply()
        outline.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]

        let menu = NSMenu()
        menu.delegate = self
        outline.headerView?.menu = menu

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(apply), name: .columnsMoved, object: nil)
        center.addObserver(self, selector: #selector(columnMoved), name: NSOutlineView.columnDidMoveNotification, object: outline)
        center.addObserver(self, selector: #selector(columnResized), name: NSOutlineView.columnDidResizeNotification, object: outline)
    }

    /// Zusatzangaben, die für die sichtbaren Spalten gelesen werden müssen.
    static var wantedDetails: Set<FileDetail> { Set(Preferences.columns.compactMap { FileDetail(rawValue: $0) }) }

    private func makeColumn(_ id: String, _ title: String, width: CGFloat, ascending: Bool) -> NSTableColumn {
        let column = NSTableColumn(identifier: .init(id))
        column.title = title
        column.minWidth = 40
        column.width = Preferences.columnWidths["\(side).\(id)"].map { CGFloat($0) } ?? width
        column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: ascending)
        if id == "size" { column.headerCell.alignment = .right }
        return column
    }

    /// Gleicht die Tabelle mit den gewählten Spalten und ihrer Reihenfolge ab.
    @objc func apply() {
        let wanted = ["name"] + Preferences.columns
        guard outline.tableColumns.map(\.identifier.rawValue) != wanted else { return }
        isAdjusting = true
        for column in outline.tableColumns where !wanted.contains(column.identifier.rawValue) {
            outline.removeTableColumn(column)
        }
        for (index, id) in wanted.enumerated() {
            if outline.column(withIdentifier: .init(id)) < 0, let entry = ListColumn.all.first(where: { $0.id == id }) {
                outline.addTableColumn(makeColumn(id, entry.title, width: entry.width, ascending: entry.ascending))
            }
            let current = outline.column(withIdentifier: .init(id))
            if current >= 0, current != index { outline.moveColumn(current, toColumn: index) }
        }
        isAdjusting = false
        // Nach einer ausgeblendeten Spalte zu sortieren wäre nicht nachvollziehbar.
        if let key = outline.sortDescriptors.first?.key, !wanted.contains(key) {
            outline.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]
        }
        fitName()
    }

    func layoutIfNeeded() {
        if abs(scroll.contentSize.width - laidOutWidth) > 0.5 { fitName() }
    }

    /// Der Name bekommt allen Platz, den die anderen Spalten übrig lassen. Reicht er nicht,
    /// lässt sich die Liste waagerecht scrollen; gewählte Spalten verschwinden nicht von selbst.
    @objc private func fitName() {
        let available = scroll.contentSize.width
        guard available > 0, let name = outline.tableColumn(withIdentifier: .init("name")) else { return }
        isAdjusting = true
        defer { isAdjusting = false }
        laidOutWidth = available
        // Den Rand der Tabelle messen statt schätzen, sonst entsteht unnötig ein Rollbalken.
        outline.tile()
        let frames = outline.tableColumns.indices.map { outline.rect(ofColumn: $0) }
        let used = (frames.map(\.maxX).max() ?? 0) + (frames.map(\.minX).min() ?? 0)
        name.width = max(160, (name.width + available - used).rounded(.down))
    }

    // MARK: Änderungen durch den Nutzer

    @objc private func columnMoved() {
        guard !isAdjusting else { return }
        Preferences.columns = outline.tableColumns.map(\.identifier.rawValue).filter { $0 != "name" }
        NotificationCenter.default.post(name: .columnsMoved, object: nil)
    }

    /// Selbst gezogene Breiten merken und den Namen anpassen, sobald die Maus losgelassen ist.
    @objc private func columnResized(_ notification: Notification) {
        guard !isAdjusting, laidOutWidth > 0,
              let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn,
              column.identifier.rawValue != "name" else { return }
        Preferences.columnWidths["\(side).\(column.identifier.rawValue)"] = Double(column.width)
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(fitName), object: nil)
        perform(#selector(fitName), with: nil, afterDelay: 0)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let visible = Preferences.columns
        for column in ListColumn.all {
            let item = NSMenuItem(title: column.title, action: #selector(toggle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = column.id
            item.state = visible.contains(column.id) ? .on : .off
            menu.addItem(item)
        }
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        var columns = Preferences.columns
        if let index = columns.firstIndex(of: id) {
            columns.remove(at: index)
        } else {
            // An der gewohnten Stelle einfügen: vor der ersten Spalte, die im Menü weiter unten steht.
            let order = ListColumn.all.map(\.id)
            let rank = order.firstIndex(of: id) ?? order.count
            let position = columns.firstIndex { (order.firstIndex(of: $0) ?? 0) > rank } ?? columns.count
            columns.insert(id, at: position)
        }
        Preferences.columns = columns
        NotificationCenter.default.post(name: .viewOptionsChanged, object: nil)
    }
}
