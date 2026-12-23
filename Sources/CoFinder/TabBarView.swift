import AppKit

/// Tab-Leiste einer Hälfte. Wie im Finder nur sichtbar, wenn es mehr als einen Tab gibt.
final class TabBarView: NSView {
    var onSelect: (Int) -> Void = { _ in }
    var onClose: (Int) -> Void = { _ in }
    private let stack = NSStackView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        stack.orientation = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    func update(titles: [String], selected: Int) {
        isHidden = titles.count < 2
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, title) in titles.enumerated() {
            let tab = TabView(title: title, isSelected: index == selected)
            tab.onSelect = { [weak self] in self?.onSelect(index) }
            tab.onClose = { [weak self] in self?.onClose(index) }
            stack.addArrangedSubview(tab)
        }
    }
}

private final class TabView: NSView {
    var onSelect: () -> Void = {}
    var onClose: () -> Void = {}
    private let isSelected: Bool

    init(title: String, isSelected: Bool) {
        self.isSelected = isSelected
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: isSelected ? .medium : .regular)
        label.textColor = isSelected ? .labelColor : .secondaryLabelColor
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Tab schließen") ?? NSImage()
        let close = NSButton(image: image, target: self, action: #selector(closeClicked))
        close.isBordered = false
        close.symbolConfiguration = .init(pointSize: 8, weight: .bold)
        close.contentTintColor = .secondaryLabelColor
        for view in [label, close] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            close.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 14),
            label.leadingAnchor.constraint(equalTo: close.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    override func draw(_ dirtyRect: NSRect) {
        let color: NSColor = isSelected ? .controlBackgroundColor : .quaternaryLabelColor
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }

    override func mouseDown(with event: NSEvent) { onSelect() }
    override func accessibilityPerformPress() -> Bool { onSelect(); return true }
    @objc private func closeClicked() { onClose() }
}
