import Foundation

/// Sortierung der Dateiliste nach einer Spalte. Bei Gleichstand entscheidet der Name.
public struct NodeOrder: Sendable {
    public var column: String
    public var ascending: Bool
    public var foldersFirst: Bool

    public init(column: String, ascending: Bool, foldersFirst: Bool) {
        self.column = column
        self.ascending = ascending
        self.foldersFirst = foldersFirst
    }

    public func sorted(_ nodes: [FileNode]) -> [FileNode] {
        nodes.sorted { a, b in
            if foldersFirst, a.isBrowsable != b.isBrowsable { return a.isBrowsable }
            let byName = a.name.localizedStandardCompare(b.name)
            let order = column == "name" ? byName : compare(a, b)
            if order == .orderedSame { return byName == .orderedAscending }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    private func compare(_ a: FileNode, _ b: FileNode) -> ComparisonResult {
        switch column {
        case "date", "created", "opened", "added":
            return (a.date(for: column) ?? .distantPast).compare(b.date(for: column) ?? .distantPast)
        case "size":
            let left = a.size ?? -1, right = b.size ?? -1
            return left == right ? .orderedSame : (left < right ? .orderedAscending : .orderedDescending)
        case "kind": return a.kind.localizedStandardCompare(b.kind)
        case "version": return a.details.version.localizedStandardCompare(b.details.version)
        case "comments": return a.details.comments.localizedStandardCompare(b.details.comments)
        case "tags": return a.tagText.localizedStandardCompare(b.tagText)
        default: return .orderedSame
        }
    }
}

extension FileNode {
    /// Datum für eine der Datumsspalten.
    public func date(for column: String) -> Date? {
        switch column {
        case "created": return details.created
        case "opened": return details.opened
        case "added": return details.added
        default: return modified
        }
    }

    public var tagText: String { details.tags.map(\.name).joined(separator: ", ") }

    /// Liefert echte Dateien; Archiveinträge werden dafür entpackt, auf Wunsch schreibgeschützt.
    public static func files(for nodes: [FileNode], readOnly: Bool) throws -> [URL] {
        var result = nodes.compactMap(\.url)
        for node in nodes {
            guard case .archive(let file, _, _) = node.container, let path = node.archivePath else { continue }
            let url = try ArchiveTool.extract([path], from: file, to: TemporaryStore.makeDirectory())[0]
            if readOnly, !node.isDirectory {
                try? FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
            }
            result.append(url)
        }
        return result
    }
}
