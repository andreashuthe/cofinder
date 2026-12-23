import AppKit

/// Dateiliste mit Commander-Tasten.
final class FileOutlineView: NSOutlineView {
    var onActivate: () -> Void = {}
    var onOpen: () -> Void = {}
    var onUp: () -> Void = {}
    var onView: () -> Void = {}
    var onSwitchPane: () -> Void = {}
    var onCopy: () -> Void = {}
    var onPaste: () -> Void = {}

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onActivate() }
        return accepted
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty {
            switch event.keyCode {
            case 36, 76: onOpen(); return       // Eingabe
            case 48: onSwitchPane(); return     // Tabulator
            case 49: onView(); return           // Leertaste wie Übersicht im Finder
            case 51: onUp(); return             // Rückschritt
            default: break
            }
        }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, !selectedRowIndexes.contains(row) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        return row >= 0 ? self.menu : nil
    }

    @objc func copy(_ sender: Any?) { onCopy() }
    @objc func paste(_ sender: Any?) { onPaste() }
}
