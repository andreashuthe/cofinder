import AppKit
import CoFinderCore

/// Kopfzeile einer Hälfte: zurück, vorwärts, Name des Orts.
final class PaneHeaderView: NSStackView {
    var onBack: () -> Void = {}
    var onForward: () -> Void = {}

    private let backButton = NSButton()
    private let forwardButton = NSButton()
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")

    var isActive = false {
        didSet { title.textColor = isActive ? .labelColor : .secondaryLabelColor }
    }

    init() {
        super.init(frame: .zero)
        configure(backButton, symbol: "chevron.left", label: "Zurück", action: #selector(backClicked))
        configure(forwardButton, symbol: "chevron.right", label: "Vorwärts", action: #selector(forwardClicked))
        icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 16).isActive = true
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .secondaryLabelColor
        title.lineBreakMode = .byTruncatingMiddle
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        for part in [backButton, forwardButton, icon, title] as [NSView] { addArrangedSubview(part) }
        spacing = 6
        edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        setHuggingPriority(.defaultHigh, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    func show(_ tab: BrowserTab) {
        title.stringValue = tab.location.title
        icon.image = tab.location.icon
        backButton.isEnabled = !tab.back.isEmpty
        forwardButton.isEnabled = !tab.forward.isEmpty
    }

    private func configure(_ button: NSButton, symbol: String, label: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.toolTip = label
        button.isBordered = false
        button.target = self
        button.action = action
        button.widthAnchor.constraint(equalToConstant: 20).isActive = true
    }

    @objc private func backClicked() { onBack() }
    @objc private func forwardClicked() { onForward() }
}

/// Pfadleiste, deren Ebenen auch durch Archive führen.
final class LocationPathControl: NSPathControl {
    var onSelect: (Location) -> Void = { _ in }
    private var locations: [Location] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        pathStyle = .standard
        controlSize = .small
        font = .systemFont(ofSize: 11)
        isEditable = false
        focusRingType = .none
        refusesFirstResponder = true
        target = self
        action = #selector(clicked)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    func show(_ location: Location) {
        locations = location.ancestry
        pathItems = locations.map { step in
            let item = NSPathControlItem()
            item.title = step.title
            item.image = step.icon
            return item
        }
    }

    @objc private func clicked() {
        guard let clicked = clickedPathItem,
              let index = pathItems.firstIndex(where: { $0 === clicked || $0 == clicked }),
              locations.indices.contains(index) else { return }
        onSelect(locations[index])
    }
}
