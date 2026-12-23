import AppKit
import CoFinderCore

private final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}

/// Kopiert und bewegt Dateien, fragt bei Namenskonflikten und zeigt den Fortschritt.
@MainActor
final class TransferController: NSObject {
    private(set) static var activeCount = 0

    private let flag = CancelFlag()
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 120),
                                styleMask: [.titled], backing: .buffered, defer: true)
    private let label = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private weak var window: NSWindow?
    private var isFinished = false

    static func start(_ sources: [URL], to directory: URL, move: Bool, window: NSWindow?,
                      then finish: @escaping @MainActor () -> Void = {}) {
        for source in sources {
            if let reason = FileTransfer.problem(source: source, directory: directory) {
                Dialogs.error("Der Vorgang ist nicht möglich.", reason)
                finish()
                return
            }
        }
        var jobs: [(URL, ConflictChoice)] = []
        var forAll: ConflictChoice?
        for source in sources {
            let target = directory.appendingPathComponent(source.lastPathComponent)
            var choice = ConflictChoice.keepBoth
            if FileTransfer.itemExists(target), !FileTransfer.isSame(source, target) {
                if let forAll {
                    choice = forAll
                } else {
                    guard let answer = askConflict(source.lastPathComponent, in: directory) else { finish(); return }
                    choice = answer.choice
                    if answer.forAll { forAll = answer.choice }
                }
            }
            if choice != .skip { jobs.append((source, choice)) }
        }
        guard !jobs.isEmpty else { finish(); return }
        TransferController(window: window, move: move).run(jobs, to: directory, move: move, then: finish)
    }

    private static func askConflict(_ name: String, in directory: URL) -> (choice: ConflictChoice, forAll: Bool)? {
        let alert = NSAlert()
        alert.messageText = "„\(name)“ gibt es in „\(directory.lastPathComponent)“ bereits."
        alert.informativeText = "Beim Ersetzen wird die vorhandene Fassung in den Papierkorb gelegt."
        alert.addButton(withTitle: "Beide behalten")
        alert.addButton(withTitle: "Ersetzen")
        alert.addButton(withTitle: "Überspringen")
        alert.addButton(withTitle: "Abbrechen")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Für alle übernehmen"
        let response = alert.runModal()
        let forAll = alert.suppressionButton?.state == .on
        switch response {
        case .alertFirstButtonReturn: return (.keepBoth, forAll)
        case .alertSecondButtonReturn: return (.replace, forAll)
        case .alertThirdButtonReturn: return (.skip, forAll)
        default: return nil
        }
    }

    private init(window: NSWindow?, move: Bool) {
        self.window = window
        super.init()
        label.stringValue = move ? "Wird bewegt …" : "Wird kopiert …"
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bar.isIndeterminate = false
        let cancel = NSButton(title: "Abbrechen", target: self, action: #selector(cancelClicked))
        cancel.keyEquivalent = "\u{1b}"
        let stack = NSStackView(views: [label, bar, cancel])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        panel.contentView = stack
        label.widthAnchor.constraint(equalToConstant: 340).isActive = true
        bar.widthAnchor.constraint(equalToConstant: 340).isActive = true
    }

    private func run(_ jobs: [(URL, ConflictChoice)], to directory: URL, move: Bool,
                     then finish: @escaping @MainActor () -> Void) {
        Self.activeCount += 1
        bar.maxValue = Double(jobs.count)
        perform(#selector(showPanel), with: nil, afterDelay: 0.5)
        let flag = self.flag
        inBackground({ () -> [String] in
            var failures: [String] = []
            for (index, job) in jobs.enumerated() {
                if flag.isSet { break }
                let name = job.0.lastPathComponent
                DispatchQueue.main.async {
                    self.bar.doubleValue = Double(index)
                    self.label.stringValue = "\(index + 1) von \(jobs.count): \(name)"
                }
                do {
                    try FileTransfer.transfer(job.0, to: directory, move: move, onConflict: job.1)
                } catch {
                    failures.append("\(name): \(error.localizedDescription)")
                }
            }
            return failures
        }) { result in
            Self.activeCount -= 1
            self.isFinished = true
            if let parent = self.panel.sheetParent { parent.endSheet(self.panel) }
            finish()
            NotificationCenter.default.post(name: .filesChanged, object: nil)
            if case .success(let failures) = result, !failures.isEmpty {
                Dialogs.error("\(failures.count) Objekt(e) konnten nicht übertragen werden.",
                              failures.prefix(8).joined(separator: "\n"))
            }
        }
    }

    @objc private func showPanel() {
        guard !isFinished, let window else { return }
        window.beginSheet(panel)
    }

    @objc private func cancelClicked() {
        flag.set()
        label.stringValue = "Wird nach dem aktuellen Objekt abgebrochen …"
    }
}

/// Öffnet Dateien für F4: zuerst nach eigener Zuordnung, sonst mit dem Standardprogramm.
@MainActor
enum EditorLauncher {
    static func open(_ url: URL) {
        let path = Preferences.editors[url.pathExtension.lowercased()]
        guard let path, FileManager.default.fileExists(atPath: path) else {
            if !NSWorkspace.shared.open(url) {
                Dialogs.error("„\(url.lastPathComponent)“ kann nicht geöffnet werden.",
                              "Für diesen Dateityp ist kein Programm festgelegt. Das geht unter Einstellungen.")
            }
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: path),
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let message = error?.localizedDescription else { return }
            DispatchQueue.main.async { Dialogs.error("Öffnen fehlgeschlagen.", message) }
        }
    }
}
