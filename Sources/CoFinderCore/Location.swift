import Foundation

/// Ein Ort, den eine Hälfte anzeigen kann: ein Ordner oder eine Ebene in einem Archiv.
public indirect enum Location: Hashable, @unchecked Sendable {
    case folder(URL)
    /// `origin` ist der Ort, an dem das Archiv liegt (kann selbst in einem Archiv sein).
    case archive(file: URL, inner: String, origin: Location)

    public static func at(_ url: URL) -> Location {
        .folder(URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: true))
    }

    public var folderURL: URL? {
        if case .folder(let url) = self { return url }
        return nil
    }

    public var isArchive: Bool { folderURL == nil }

    public var title: String {
        switch self {
        case .folder(let url):
            return FileManager.default.displayName(atPath: url.path)
        case .archive(let file, let inner, _):
            return inner.isEmpty ? file.lastPathComponent : (inner as NSString).lastPathComponent
        }
    }

    public var displayPath: String {
        switch self {
        case .folder(let url):
            return url.path
        case .archive(let file, let inner, let origin):
            let base = (origin.displayPath as NSString).appendingPathComponent(file.lastPathComponent)
            return inner.isEmpty ? base : (base as NSString).appendingPathComponent(inner)
        }
    }

    /// Übergeordneter Ort und der Name, der dort markiert werden soll.
    public var parent: (location: Location, childName: String)? {
        switch self {
        case .folder(let url):
            guard url.path != "/" else { return nil }
            return (.at(url.deletingLastPathComponent()), url.lastPathComponent)
        case .archive(let file, let inner, let origin):
            if inner.isEmpty { return (origin, file.lastPathComponent) }
            let up = (inner as NSString).deletingLastPathComponent
            return (.archive(file: file, inner: up, origin: origin), (inner as NSString).lastPathComponent)
        }
    }

    /// Alle Ebenen von der Wurzel bis hierher, für die Pfadleiste.
    public var ancestry: [Location] {
        var result: [Location] = [self]
        var current = self
        while let next = current.parent?.location {
            result.insert(next, at: 0)
            current = next
        }
        return result
    }
}
