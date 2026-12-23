import Foundation
import PDFKit

public struct SearchQuery: Sendable {
    public var root: Location
    /// Mehrere Muster mit `;` trennen. Ohne `*` oder `?` genügt ein Teil des Namens.
    public var namePattern: String
    public var text: String
    public var caseSensitive: Bool
    public var includeArchives: Bool
    public var includeHidden: Bool

    public init(root: Location, namePattern: String, text: String, caseSensitive: Bool,
                includeArchives: Bool, includeHidden: Bool) {
        self.root = root
        self.namePattern = namePattern
        self.text = text
        self.caseSensitive = caseSensitive
        self.includeArchives = includeArchives
        self.includeHidden = includeHidden
    }
}

public struct SearchHit: Sendable {
    public let container: Location
    public let name: String
    public let line: Int?
    public let snippet: String
    public var displayPath: String { (container.displayPath as NSString).appendingPathComponent(name) }
}

public struct SearchSummary: Sendable {
    public var scanned = 0
    public var hits = 0
    public var skipped = 0
    public var limitReached = false
    public var cancelled = false
    public init() {}
}

public enum NamePattern {
    public static func matches(_ name: String, pattern: String) -> Bool {
        let parts = pattern.split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return true }
        let candidate = name.precomposedStringWithCanonicalMapping
        return parts.contains { part in
            let hasWildcard = part.contains("*") || part.contains("?")
            let glob = (hasWildcard ? part : "*\(part)*").precomposedStringWithCanonicalMapping
            return fnmatch(glob, candidate, FNM_CASEFOLD) == 0
        }
    }
}

public final class ContentSearch: @unchecked Sendable {
    public static let maximumHits = 5000
    public static let maximumFileSize = 200 * 1024 * 1024
    public static let maximumArchiveSize = 1024 * 1024 * 1024

    private let query: SearchQuery
    private let lock = NSLock()
    private var stopRequested = false
    private var summary = SearchSummary()
    private var batch: [SearchHit] = []
    private var lastDelivery = Date.distantPast
    private var deliver: ([SearchHit], SearchSummary) -> Void = { _, _ in }

    public init(_ query: SearchQuery) { self.query = query }

    public func cancel() {
        lock.lock()
        stopRequested = true
        lock.unlock()
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopRequested
    }

    /// Läuft synchron; vom Hintergrund aus aufrufen. `onBatch` meldet Treffer gebündelt.
    @discardableResult
    public func run(onBatch: @escaping @Sendable ([SearchHit], SearchSummary) -> Void) -> SearchSummary {
        deliver = onBatch
        switch query.root {
        case .folder(let url):
            walk(url) { .at($0.deletingLastPathComponent()) }
        case .archive(let file, let inner, let origin):
            searchArchive(file, inner: inner, origin: origin)
        }
        summary.cancelled = isStopped && !summary.limitReached
        flush(force: true)
        return summary
    }

    private func walk(_ root: URL, container: (URL) -> Location) {
        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !query.includeHidden { options.insert(.skipsHiddenFiles) }
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let items = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: options,
            errorHandler: { _, _ in self.summary.skipped += 1; return true }) else { return }
        for case let url as URL in items {
            if isStopped { return }
            autoreleasepool { visit(url, container: container(url)) }
        }
    }

    private func visit(_ url: URL, container: Location) {
        let name = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        let isFile = values?.isRegularFile ?? false
        let size = values?.fileSize ?? 0
        summary.scanned += 1

        if NamePattern.matches(name, pattern: query.namePattern) {
            if query.text.isEmpty {
                add(SearchHit(container: container, name: name, line: nil, snippet: ""))
            } else if isFile {
                if size > Self.maximumFileSize || Self.isOnlyInCloud(url) {
                    summary.skipped += 1
                } else if let match = contentMatch(url) {
                    add(SearchHit(container: container, name: name, line: match.line, snippet: match.snippet))
                }
            }
        }
        if query.includeArchives, isFile, ArchiveType.isArchive(name) {
            if size > Self.maximumArchiveSize || Self.isOnlyInCloud(url) {
                summary.skipped += 1
            } else {
                searchArchive(url, inner: "", origin: container)
            }
        }
        flush(force: false)
    }

    private func contentMatch(_ url: URL) -> TextContent.Match? {
        if url.pathExtension.lowercased() == "pdf" {
            guard let document = PDFDocument(url: url) else { summary.skipped += 1; return nil }
            for index in 0..<document.pageCount {
                if isStopped { return nil }
                guard let text = document.page(at: index)?.string else { continue }
                if let match = TextContent.firstMatch(of: query.text, in: text, caseSensitive: query.caseSensitive) {
                    return TextContent.Match(line: match.line, snippet: "Seite \(index + 1): \(match.snippet)")
                }
            }
            return nil
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { summary.skipped += 1; return nil }
        guard let text = TextContent.decode(data) else { return nil }
        return TextContent.firstMatch(of: query.text, in: text, caseSensitive: query.caseSensitive)
    }

    private func searchArchive(_ file: URL, inner: String, origin: Location) {
        do {
            if query.text.isEmpty {
                for entry in try ArchiveCatalog.load(file).allEntries {
                    if isStopped { return }
                    guard inner.isEmpty || entry.path.hasPrefix(inner + "/") else { continue }
                    summary.scanned += 1
                    guard NamePattern.matches(entry.name, pattern: query.namePattern) else { continue }
                    let parent = (entry.path as NSString).deletingLastPathComponent
                    add(SearchHit(container: .archive(file: file, inner: parent, origin: origin),
                                  name: entry.name, line: nil, snippet: ""))
                }
                return
            }
            let directory = try TemporaryStore.makeDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            var start = directory
            if inner.isEmpty {
                try ArchiveTool.extractAll(from: file, to: directory)
            } else {
                start = try ArchiveTool.extract([inner], from: file, to: directory)[0]
            }
            let base = directory.resolvingSymlinksInPath().pathComponents.count
            guard let items = FileManager.default.enumerator(
                at: start, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
            for case let url as URL in items {
                if isStopped { return }
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let name = url.lastPathComponent
                summary.scanned += 1
                guard NamePattern.matches(name, pattern: query.namePattern) else { continue }
                autoreleasepool {
                    guard let match = contentMatch(url) else { return }
                    let parts = url.resolvingSymlinksInPath().pathComponents.dropFirst(base).dropLast()
                    add(SearchHit(container: .archive(file: file, inner: parts.joined(separator: "/"), origin: origin),
                                  name: name, line: match.line, snippet: match.snippet))
                }
                flush(force: false)
            }
        } catch {
            summary.skipped += 1
        }
    }

    private func add(_ hit: SearchHit) {
        guard !summary.limitReached else { return }
        batch.append(hit)
        summary.hits += 1
        if summary.hits >= Self.maximumHits {
            summary.limitReached = true
            cancel()
        }
    }

    private func flush(force: Bool) {
        guard force || Date().timeIntervalSince(lastDelivery) > 0.2 else { return }
        lastDelivery = Date()
        deliver(batch, summary)
        batch = []
    }

    /// Nur in iCloud liegende Dateien würden beim Lesen heruntergeladen.
    static func isOnlyInCloud(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return info.st_flags & 0x4000_0000 != 0   // SF_DATALESS
    }
}
