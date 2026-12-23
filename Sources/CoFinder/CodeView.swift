import AppKit

/// Textansicht mit Syntaxfarben und einer Leiste für Sprache und Theme.
@MainActor
final class CodeView: NSView {
    let textView: NSTextView
    private let scroll: NSScrollView
    private let text: String
    private var language = ""
    private var isReady = false
    private var generation = 0

    private let colorBox = NSButton(checkboxWithTitle: "Syntaxfarben", target: nil, action: nil)
    private let languagePopup = NSPopUpButton()
    private let themePopup = NSPopUpButton()

    init(text: String, fileName: String?) {
        self.text = text
        scroll = NSTextView.scrollableTextView()
        textView = scroll.documentView as? NSTextView ?? NSTextView()
        super.init(frame: NSRect(x: 0, y: 0, width: 820, height: 640))
        buildContent()
        textView.isRichText = false   // vor dem Text setzen, sonst gehen Attribute verloren
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.textStorage?.setAttributedString(
            NSAttributedString(string: text, attributes: SyntaxHighlighter.baseAttributes(nil)))
        restyle()
        prepareLanguages(fileName)
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    private func buildContent() {
        colorBox.state = Preferences.syntaxColors ? .on : .off
        colorBox.target = self
        colorBox.action = #selector(colorsToggled)

        languagePopup.addItem(withTitle: "Nur Text")
        languagePopup.lastItem?.representedObject = ""
        languagePopup.target = self
        languagePopup.action = #selector(languageChosen)
        languagePopup.toolTip = "Sprache"

        for dark in [false, true] {
            if dark { themePopup.menu?.addItem(.separator()) }
            for theme in SyntaxHighlighter.shared.themes where theme.dark == dark {
                let item = NSMenuItem(title: theme.name, action: nil, keyEquivalent: "")
                item.representedObject = theme.id
                themePopup.menu?.addItem(item)
            }
        }
        themePopup.target = self
        themePopup.action = #selector(themeChosen)
        themePopup.toolTip = "Theme für das aktuelle Erscheinungsbild"

        for control in [colorBox, languagePopup, themePopup] as [NSControl] { control.controlSize = .small }
        let bar = NSStackView(views: [colorBox, NSView(), languagePopup, themePopup])
        bar.edgeInsets = NSEdgeInsets(top: 5, left: 12, bottom: 6, right: 12)
        bar.setHuggingPriority(.defaultHigh, for: .vertical)
        for part in [scroll, bar] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            addSubview(part)
            part.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
            part.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    /// Fragt highlight.js im Hintergrund. Färbt es gerade eine andere Datei ein, wartet nur diese Abfrage,
    /// nicht die Oberfläche; der Text ist längst sichtbar.
    private func prepareLanguages(_ fileName: String?) {
        let firstLine = String(text.prefix(200).prefix { !$0.isNewline })
        inBackground({ () -> (list: [SyntaxLanguage], detected: String) in
            let highlighter = SyntaxHighlighter.shared
            let detected = fileName.map { highlighter.language(fileName: $0, firstLine: firstLine) } ?? ""
            return (highlighter.languages(), detected)
        }) { result in
            guard case .success(let found) = result else { return }
            for entry in found.list {
                // Über das Menü statt addItem(withTitle:), das gleichnamige Einträge ersetzen würde.
                let item = NSMenuItem(title: entry.name, action: nil, keyEquivalent: "")
                item.representedObject = entry.id
                self.languagePopup.menu?.addItem(item)
            }
            self.language = found.detected
            self.isReady = true
            self.select(self.language, in: self.languagePopup)
            self.restyle()
        }
    }

    private func select(_ value: String, in popup: NSPopUpButton) {
        let index = popup.indexOfItem(withRepresentedObject: value)
        if index >= 0 { popup.selectItem(at: index) }
    }

    @objc private func colorsToggled() {
        Preferences.syntaxColors = colorBox.state == .on
        restyle()
    }

    @objc private func languageChosen() {
        language = languagePopup.selectedItem?.representedObject as? String ?? ""
        restyle()
    }

    @objc private func themeChosen() {
        guard let id = themePopup.selectedItem?.representedObject as? String else { return }
        Preferences.setTheme(id, dark: isDark)
        restyle()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        restyle()
    }

    private func restyle() {
        generation += 1
        let current = generation
        let enabled = Preferences.syntaxColors
        languagePopup.isEnabled = enabled && isReady
        themePopup.isEnabled = enabled
        let theme = enabled ? SyntaxHighlighter.shared.theme(id: Preferences.theme(dark: isDark)) : nil
        if let theme { select(theme.id, in: themePopup) }

        // Das Theme bestimmt auch, ob Auswahl und Scrollbalken hell oder dunkel erscheinen.
        scroll.appearance = theme.flatMap { NSAppearance(named: $0.dark ? .darkAqua : .aqua) }
        let background = theme.map { NSColor(hex: $0.background) } ?? .textBackgroundColor
        textView.backgroundColor = background
        scroll.backgroundColor = background
        recolor(SyntaxHighlighter.baseAttributes(theme))

        guard let theme, !language.isEmpty else { return }
        let text = self.text, language = self.language
        inBackground({ Highlighted(text: SyntaxHighlighter.shared.highlight(text, language: language, theme: theme)) }) { result in
            guard current == self.generation, case .success(let highlighted) = result, let colored = highlighted.text else { return }
            self.replaceText(colored)
        }
    }

    private func recolor(_ attributes: [NSAttributedString.Key: Any]) {
        guard let storage = textView.textStorage else { return }
        storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
    }

    /// Tauscht nur die Farben; Auswahl und Scrollposition bleiben erhalten.
    private func replaceText(_ colored: NSAttributedString) {
        let selection = textView.selectedRanges
        let position = scroll.contentView.bounds.origin
        textView.textStorage?.setAttributedString(colored)
        textView.selectedRanges = selection
        scroll.contentView.scroll(to: position)
        scroll.reflectScrolledClipView(scroll.contentView)
    }
}

/// Der fertige Text wird nach der Übergabe nicht mehr verändert.
private struct Highlighted: @unchecked Sendable { let text: NSAttributedString? }
