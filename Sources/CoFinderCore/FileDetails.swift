import CoreServices
import Foundation

/// Zusätzliche Angaben, die nur gelesen werden, wenn ihre Spalte sichtbar ist.
public enum FileDetail: String, CaseIterable, Sendable {
    case created, opened, added, version, comments, tags
}

public struct FileTag: Equatable, Sendable {
    public let name: String
    /// Farbnummer des Finders: 0 ohne, 1 Grau, 2 Grün, 3 Lila, 4 Blau, 5 Gelb, 6 Rot, 7 Orange.
    public let color: Int
}

public struct FileDetails: Sendable {
    public var created: Date?
    public var opened: Date?
    public var added: Date?
    public var version = ""
    public var comments = ""
    public var tags: [FileTag] = []

    public init() {}

    static func read(_ url: URL, _ wanted: Set<FileDetail>) -> FileDetails {
        var result = FileDetails()
        if wanted.contains(.created) || wanted.contains(.added) {
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .addedToDirectoryDateKey])
            result.created = values?.creationDate
            result.added = values?.addedToDirectoryDate
        }
        if wanted.contains(.tags) { result.tags = tags(of: url) }
        // Diese drei Angaben kennt nur der Spotlight-Index.
        if !wanted.isDisjoint(with: [.opened, .version, .comments]), let item = MDItemCreateWithURL(nil, url as CFURL) {
            if wanted.contains(.opened) { result.opened = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date }
            if wanted.contains(.version) { result.version = MDItemCopyAttribute(item, kMDItemVersion) as? String ?? "" }
            if wanted.contains(.comments) { result.comments = MDItemCopyAttribute(item, kMDItemFinderComment) as? String ?? "" }
        }
        return result
    }

    private static func tags(of url: URL) -> [FileTag] {
        let attribute = "com.apple.metadata:_kMDItemUserTags"
        let length = getxattr(url.path, attribute, nil, 0, 0, 0)
        guard length > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: length)
        guard getxattr(url.path, attribute, &bytes, length, 0, 0) == length,
              let list = try? PropertyListSerialization.propertyList(from: Data(bytes), format: nil) as? [String] else { return [] }
        return list.map(parseTag)
    }

    /// Der Finder speichert Tags als „Name“ oder „Name⏎Farbnummer“.
    static func parseTag(_ text: String) -> FileTag {
        let parts = text.components(separatedBy: "\n")
        return FileTag(name: parts[0], color: parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
    }
}
