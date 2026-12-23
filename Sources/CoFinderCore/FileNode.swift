import Foundation
import UniformTypeIdentifiers

/// Eine Zeile in der Dateiliste.
public final class FileNode: @unchecked Sendable {
    public let name: String
    public let container: Location
    /// Echte Datei auf der Platte; `nil` bei Archiveinträgen.
    public let url: URL?
    /// Pfad innerhalb des Archivs; `nil` bei echten Dateien.
    public let archivePath: String?
    public let isDirectory: Bool
    public let isPackage: Bool
    public let size: Int64?
    public let modified: Date?
    public let kind: String
    public var children: [FileNode]?
    public var details = FileDetails()

    public init(name: String, container: Location, url: URL?, archivePath: String?,
                isDirectory: Bool, isPackage: Bool, size: Int64?, modified: Date?, kind: String) {
        self.name = name
        self.container = container
        self.url = url
        self.archivePath = archivePath
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.size = size
        self.modified = modified
        self.kind = kind
    }

    public var isBrowsable: Bool { isDirectory && !isPackage }
    public var key: String { (container.displayPath as NSString).appendingPathComponent(name) }

    /// Der Ort, der sich öffnet, wenn man in diesen Ordner wechselt.
    public var directoryLocation: Location? {
        guard isDirectory else { return nil }
        if let url { return .at(url) }
        if let archivePath, case .archive(let file, _, let origin) = container {
            return .archive(file: file, inner: archivePath, origin: origin)
        }
        return nil
    }
}

public enum DirectoryLister {
    private static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey,
        .localizedTypeDescriptionKey, .isSymbolicLinkKey
    ]

    public static func list(_ location: Location, showHidden: Bool,
                            details: Set<FileDetail> = []) throws -> [FileNode] {
        switch location {
        case .folder(let folder):
            let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
            let urls = try FileManager.default.contentsOfDirectory(
                at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: keys, options: options)
            return urls.map { url in
                let node = Self.node(for: url, in: location)
                if !details.isEmpty { node.details = FileDetails.read(url, details) }
                return node
            }
        case .archive(let file, let inner, _):
            let catalog = try ArchiveCatalog.load(file)
            return catalog.children(of: inner)
                .filter { showHidden || !($0.name.hasPrefix(".") || $0.name == "__MACOSX") }
                .map { entry in
                    FileNode(name: entry.name, container: location, url: nil, archivePath: entry.path,
                             isDirectory: entry.isDirectory, isPackage: false,
                             size: entry.isDirectory ? nil : entry.size,
                             modified: entry.modified, kind: archiveKind(entry))
                }
        }
    }

    public static func node(for url: URL, in container: Location) -> FileNode {
        let values = try? url.resourceValues(forKeys: Set(keys))
        var isDirectory = values?.isDirectory ?? false
        if values?.isSymbolicLink == true {
            var flag: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) { isDirectory = flag.boolValue }
        }
        return FileNode(name: url.lastPathComponent, container: container, url: url, archivePath: nil,
                        isDirectory: isDirectory, isPackage: values?.isPackage ?? false,
                        size: isDirectory ? nil : values?.fileSize.map { Int64($0) },
                        modified: values?.contentModificationDate,
                        kind: values?.localizedTypeDescription ?? "")
    }

    private static func archiveKind(_ entry: ArchiveEntry) -> String {
        if entry.isDirectory { return "Ordner" }
        let ext = (entry.name as NSString).pathExtension
        return UTType(filenameExtension: ext)?.localizedDescription ?? "Dokument"
    }
}
