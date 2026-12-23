import AppKit
import CoFinderCore

/// Zeigt zwei Dateien nebeneinander. Beide Seiten teilen sich eine Tabelle und scrollen dadurch immer gemeinsam.
@MainActor
final class CompareWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static var open: [CompareWindowController] = []

    private var left: [String] = []
    private var right: [String] = []
    private var rows: [DiffRow] = []
    private var visible: [DiffRow] = []

    private let table = NSTableView()
    private let summary = NSTextField(labelWithString: "Dateien werden verglichen …")
    private let onlyDifferences = NSButton(checkboxWithTitle: "Nur Unterschiede", target: nil, action: nil)
    private let previousButton = NSButton()
    private let nextButton = NSButton()
    private let leftDetail = NSTextField(wrappingLabelWithString: "")
    private let rightDetail = NSTextField(wrappingLabelWithString: "")

    static func show(_ left: URL, _ right: URL, titles: (String, String)) {
        let controller = CompareWindowController(titles: titles)
        open.append(controller)
        controller.showWindow(nil)
        inBackground({ try FileComparer.compare(left, right) }) { result in
            switch result {
            case .success(let comparison): controller.display(comparison)
            case .failure(let error): controller.summary.stringValue = "Vergleich fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    private init(titles: (String, String)) {
        let window = ViewerWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
        window.title = "Dateien vergleichen"
        window.subtitle = "Nur lesen"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 360)
        window.center()
        super.init(window: window)
        window.delegate = self
        buildContent(titles)
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    private func buildContent(_ titles: (String, String)) {
        configure(previousButton, "chevron.up", "Vorheriger Unterschied (⌘↑)", NSUpArrowFunctionKey, #selector(previousDifference))
        configure(nextButton, "chevron.down", "Nächster Unterschied (⌘↓)", NSDownArrowFunctionKey, #selector(nextDifference))
        onlyDifferences.target = self
        onlyDifferences.action = #selector(updateVisible)
        onlyDifferences.isEnabled = false
        summary.lineBreakMode = .byTruncatingTail
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = NSStackView(views: [summary, NSView(), onlyDifferences, previousButton, nextButton])

        for (id, title, width) in [("leftNumber", "", 48.0), ("left", titles.0, 480.0),
                                   ("rightNumber", "", 48.0), ("right", titles.1, 480.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.headerToolTip = title
            column.width = width
            column.minWidth = 40
            column.resizingMask = id.hasSuffix("Number") ? [] : [.autoresizingMask, .userResizingMask]
            table.addTableColumn(column)
        }
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.style = .plain
        table.rowHeight = 18
        table.intercellSpacing = .zero
        table.allowsColumnReordering = false
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        // Lange Zeilen sind in der Tabelle gekürzt; hier steht die markierte Zeile ausführlicher.
        for label in [leftDetail, rightDetail] {
            label.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            label.isSelectable = true
            label.maximumNumberOfLines = 4
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let details = NSStackView(views: [leftDetail, rightDetail])
        details.distribution = .fillEqually
        details.alignment = .top
        details.spacing = 12

        let stack = NSStackView(views: [bar, scroll, details])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        window?.contentView = stack
        for part in [bar, scroll, details] as [NSView] {
            part.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -24).isActive = true
        }
        bar.setHuggingPriority(.defaultHigh, for: .vertical)
        details.setHuggingPriority(.defaultHigh, for: .vertical)
    }

    private func configure(_ button: NSButton, _ symbol: String, _ label: String, _ key: Int, _ action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.bezelStyle = .rounded
        button.toolTip = label
        button.keyEquivalent = MainMenu.key(key)
        button.keyEquivalentModifierMask = .command
        button.target = self
        button.action = action
        button.isEnabled = false
    }

    private func display(_ comparison: FileComparison) {
        switch comparison {
        case .identical:
            summary.stringValue = "Die Dateien sind identisch."
        case .onlyEncoding:
            summary.stringValue = "Der Text ist gleich. Nur Zeilenenden oder Zeichenkodierung unterscheiden sich."
        case .binary(let position, let leftSize, let rightSize):
            func format(_ size: Int64) -> String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
            summary.stringValue = "Die Dateien sind verschieden: erste Abweichung an Byte \(position + 1), "
                + "Größe links \(format(leftSize)), rechts \(format(rightSize))."
        case .text(let left, let right, let rows):
            self.left = left
            self.right = right
            self.rows = rows
            let changed = rows.filter { $0.kind == .changed }.count
            let onlyLeft = rows.filter { $0.kind == .leftOnly }.count
            let onlyRight = rows.filter { $0.kind == .rightOnly }.count
            summary.stringValue = "\(changed) Zeilen geändert, \(onlyLeft) nur links, \(onlyRight) nur rechts"
            for control in [onlyDifferences, previousButton, nextButton] { control.isEnabled = true }
            updateVisible()
            nextDifference()
            window?.makeFirstResponder(table)
        }
        summary.toolTip = summary.stringValue
    }

    @objc private func updateVisible() {
        visible = onlyDifferences.state == .on ? rows.filter { $0.kind != .same } : rows
        table.reloadData()
    }

    // MARK: Sprung zwischen Unterschieden

    /// Erste Zeile eines zusammenhängenden Blocks von Unterschieden.
    private func startsBlock(_ row: Int) -> Bool {
        guard visible[row].kind != .same else { return false }
        return onlyDifferences.state == .on || row == 0 || visible[row - 1].kind == .same
    }

    @objc private func nextDifference() {
        let start = table.selectedRow + 1
        guard start < visible.count, let row = (start..<visible.count).first(where: { self.startsBlock($0) }) else { NSSound.beep(); return }
        jump(to: row)
    }

    @objc private func previousDifference() {
        let end = table.selectedRow
        guard end > 0, let row = (0..<end).last(where: { self.startsBlock($0) }) else { NSSound.beep(); return }
        jump(to: row)
    }

    private func jump(to row: Int) {
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(min(row + 6, visible.count - 1))
        table.scrollRowToVisible(max(row - 3, 0))
        table.scrollRowToVisible(row)
    }

    // MARK: Tabelle

    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier, visible.indices.contains(row) else { return nil }
        let label = tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField ?? {
            let label = NSTextField(labelWithString: "")
            label.identifier = id
            label.lineBreakMode = .byTruncatingTail
            return label
        }()
        let item = visible[row]
        let isLeft = id.rawValue.hasPrefix("left")
        let index = isLeft ? item.left : item.right
        label.drawsBackground = item.kind != .same
        label.backgroundColor = color(item.kind, isMissing: index == nil)
        if id.rawValue.hasSuffix("Number") {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.textColor = .tertiaryLabelColor
            label.alignment = .right
            label.stringValue = index.map { "\($0 + 1) " } ?? ""
        } else {
            label.attributedStringValue = text(item, isLeft: isLeft)
            // Farbe allein reicht nicht für alle; VoiceOver nennt die Art des Unterschieds.
            label.setAccessibilityLabel(describe(item.kind) + label.stringValue)
        }
        return label
    }

    private func describe(_ kind: DiffRow.Kind) -> String {
        switch kind {
        case .same: return ""
        case .changed: return "Geändert: "
        case .leftOnly: return "Nur links: "
        case .rightOnly: return "Nur rechts: "
        }
    }

    private func color(_ kind: DiffRow.Kind, isMissing: Bool) -> NSColor {
        if isMissing { return .quaternaryLabelColor }
        switch kind {
        case .same: return .clear
        case .changed: return .systemYellow.withAlphaComponent(0.18)
        case .leftOnly: return .systemRed.withAlphaComponent(0.18)
        case .rightOnly: return .systemGreen.withAlphaComponent(0.18)
        }
    }

    private func line(_ item: DiffRow, isLeft: Bool) -> String? {
        guard let index = isLeft ? item.left : item.right else { return nil }
        let full = isLeft ? left[index] : right[index]
        return String(full.prefix(2000)).replacingOccurrences(of: "\t", with: "    ")
    }

    private func text(_ item: DiffRow, isLeft: Bool) -> NSAttributedString {
        guard let own = line(item, isLeft: isLeft) else { return NSAttributedString(string: "") }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let result = NSMutableAttributedString(string: own, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style
        ])
        // Innerhalb geänderter Zeilen nur die abweichende Mitte kräftig hinterlegen.
        if item.kind == .changed, let other = line(item, isLeft: !isLeft) {
            let a = Array(own), b = Array(other)
            var start = 0
            while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
            var end = 0
            while end < min(a.count, b.count) - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
            let before = String(a[..<start]).utf16.count
            let length = String(a[start..<(a.count - end)]).utf16.count
            result.addAttribute(.backgroundColor, value: NSColor.systemOrange.withAlphaComponent(0.45),
                                range: NSRange(location: before, length: length))
        }
        return result
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let item = visible.indices.contains(table.selectedRow) ? visible[table.selectedRow] : nil
        leftDetail.stringValue = item.flatMap { line($0, isLeft: true) } ?? ""
        rightDetail.stringValue = item.flatMap { line($0, isLeft: false) } ?? ""
    }

    @objc func compareFiles(_ sender: Any?) { window?.performClose(nil) }
    @objc func closeTab(_ sender: Any?) { window?.performClose(nil) }

    func windowWillClose(_ notification: Notification) {
        Self.open.removeAll { $0 === self }
    }
}
