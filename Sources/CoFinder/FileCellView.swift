import AppKit
import CoFinderCore
import UniformTypeIdentifiers

/// Eine Zelle der Dateiliste.
final class FileCellView: NSTableCellView {
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()

    private let column: String
    private let label = NSTextField(labelWithString: "")
    private var isName: Bool { column == "name" }

    init(_ id: NSUserInterfaceItemIdentifier) {
        column = id.rawValue
        super.init(frame: .zero)
        identifier = id
        label.lineBreakMode = isName ? .byTruncatingMiddle : .byTruncatingTail
        label.alignment = column == "size" ? .right : .natural
        label.font = .systemFont(ofSize: isName ? 13 : 12)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        var leading = label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2)
        if isName {
            let image = NSImageView()
            image.translatesAutoresizingMaskIntoConstraints = false
            addSubview(image)
            imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16),
                image.heightAnchor.constraint(equalToConstant: 16)
            ])
            leading = label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6)
        }
        NSLayoutConstraint.activate([
            leading,
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("Nicht verwendet") }

    /// `mark` ist das Ergebnis eines Ordnervergleichs und färbt nur den Namen.
    func show(_ node: FileNode, mark: CompareStatus?) {
        let text = content(of: node)
        label.stringValue = text
        label.textColor = isName ? .labelColor : .secondaryLabelColor
        toolTip = text
        if column == "tags" { label.attributedStringValue = coloredTags(node.details.tags) }
        guard isName else { return }
        imageView?.image = node.icon
        switch mark {
        case .onlyHere?: highlight(.systemGreen, node.name, "Nur in dieser Hälfte")
        case .different?: highlight(.systemOrange, node.name, "Unterscheidet sich von der anderen Hälfte")
        case .unknown?: highlight(.systemRed, node.name, "Konnte nicht verglichen werden")
        case .same?, nil: break
        }
    }

    private func highlight(_ color: NSColor, _ name: String, _ note: String) {
        label.textColor = color
        toolTip = "\(name)\n\(note)"
    }

    private func content(of node: FileNode) -> String {
        switch column {
        case "date", "created", "opened", "added":
            return node.date(for: column).map { Self.dateFormatter.string(from: $0) } ?? "--"
        case "size": return node.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "--"
        case "kind": return node.kind
        case "version": return node.details.version.isEmpty ? "--" : node.details.version
        case "comments": return node.details.comments
        case "tags": return node.tagText
        default: return node.name
        }
    }

    /// Tags mit farbigem Punkt davor.
    private func coloredTags(_ tags: [FileTag]) -> NSAttributedString {
        let colors: [NSColor?] = [nil, .systemGray, .systemGreen, .systemPurple, .systemBlue, .systemYellow, .systemRed, .systemOrange]
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style
        ]
        let result = NSMutableAttributedString()
        for tag in tags {
            if result.length > 0 { result.append(NSAttributedString(string: "  ", attributes: base)) }
            if colors.indices.contains(tag.color), let color = colors[tag.color] {
                result.append(NSAttributedString(string: "● ", attributes: base.merging([.foregroundColor: color]) { $1 }))
            }
            result.append(NSAttributedString(string: tag.name, attributes: base))
        }
        return result
    }
}

extension FileNode {
    @MainActor var icon: NSImage {
        if let url { return NSWorkspace.shared.icon(forFile: url.path) }
        if isDirectory { return NSWorkspace.shared.icon(for: .folder) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: (name as NSString).pathExtension) ?? .data)
    }
}

extension Location {
    /// Kleines Symbol für Kopfzeile und Pfadleiste.
    @MainActor var icon: NSImage {
        let image: NSImage
        switch self {
        case .folder(let url): image = NSWorkspace.shared.icon(forFile: url.path)
        case .archive(let file, let inner, _):
            image = inner.isEmpty ? NSWorkspace.shared.icon(forFile: file.path) : NSWorkspace.shared.icon(for: .folder)
        }
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}
