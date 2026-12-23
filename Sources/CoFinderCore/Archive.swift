import Foundation

public struct ArchiveEntry: Equatable, Sendable {
    /// Bereinigter Pfad ohne führendes `./` und ohne Schrägstrich am Ende.
    public let path: String
    /// Name genau so, wie er im Archiv steht. Wird zum Entpacken gebraucht.
    public let rawName: String
    public let isDirectory: Bool
    public let size: Int64
    public let modified: Date?
    public var name: String { (path as NSString).lastPathComponent }
}

public struct ArchiveError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum ArchiveType {
    static let suffixes = [
        ".zip", ".7z", ".rar", ".tar", ".tar.gz", ".tgz", ".tar.bz2", ".tbz", ".tbz2",
        ".tar.xz", ".txz", ".tar.zst", ".jar", ".war", ".ear", ".cbz", ".cbr", ".cpio", ".iso", ".xar"
    ]
    public static func isArchive(_ name: String) -> Bool {
        let lower = name.lowercased()
        return suffixes.contains { lower.hasSuffix($0) }
    }
}

/// Zeilenweise Auswertung von `bsdtar -tv`.
public enum ArchiveListingParser {
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                 "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let pattern = try! NSRegularExpression(pattern:
        "^(\\S)\\S*\\s+\\d+\\s+.*?\\s(\\d+)\\s+(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\\s+(\\d{1,2})\\s+(\\d{1,2}:\\d{2}|\\d{4}) (.+)$")

    public static func parse(_ text: String, now: Date = Date()) -> [ArchiveEntry] {
        text.split(separator: "\n").compactMap { parseLine(String($0), now: now) }
    }

    static func parseLine(_ line: String, now: Date) -> ArchiveEntry? {
        let ns = line as NSString
        guard let match = pattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ index: Int) -> String { ns.substring(with: match.range(at: index)) }

        let type = group(1)
        var escaped = group(6)
        if type == "l", let arrow = escaped.range(of: " -> ") { escaped = String(escaped[..<arrow.lowerBound]) }
        if type == "h", let link = escaped.range(of: " link to ") { escaped = String(escaped[..<link.lowerBound]) }
        let raw = unescape(escaped)
        guard let path = normalize(raw) else { return nil }
        let date = date(month: group(3), day: group(4), yearOrTime: group(5), now: now)
        return ArchiveEntry(path: path, rawName: raw, isDirectory: type == "d" || raw.hasSuffix("/"),
                            size: Int64(group(2)) ?? 0, modified: date)
    }

    static func normalize(_ raw: String) -> String? {
        let parts = raw.split(separator: "/").map(String.init).filter { $0 != "." }
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        return parts.joined(separator: "/")
    }

    /// bsdtar schreibt nicht druckbare Bytes als `\ooo`, den Backslash als `\\`.
    static func unescape(_ text: String) -> String {
        guard text.contains("\\") else { return text }
        let input = Array(text.utf8)
        let simple: [UInt8: UInt8] = [
            UInt8(ascii: "a"): 7, UInt8(ascii: "b"): 8, UInt8(ascii: "t"): 9, UInt8(ascii: "n"): 10,
            UInt8(ascii: "v"): 11, UInt8(ascii: "f"): 12, UInt8(ascii: "r"): 13, UInt8(ascii: "\\"): 92
        ]
        var output: [UInt8] = []
        var index = 0
        while index < input.count {
            guard input[index] == 92, index + 1 < input.count else {
                output.append(input[index]); index += 1; continue
            }
            let next = input[index + 1]
            if index + 3 < input.count, input[(index + 1)...(index + 3)].allSatisfy({ $0 >= 48 && $0 <= 55 }) {
                let value = Int(next - 48) * 64 + Int(input[index + 2] - 48) * 8 + Int(input[index + 3] - 48)
                output.append(UInt8(truncatingIfNeeded: value)); index += 4
            } else if let byte = simple[next] {
                output.append(byte); index += 2
            } else {
                output.append(92); index += 1
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    /// Bei Daten im letzten halben Jahr nennt bsdtar nur die Uhrzeit. Dann gilt das Jahr, das am nächsten an heute liegt.
    static func date(month: String, day: String, yearOrTime: String, now: Date) -> Date? {
        guard let monthIndex = months.firstIndex(of: month), let day = Int(day) else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        var parts = DateComponents()
        parts.month = monthIndex + 1
        parts.day = day
        let time = yearOrTime.split(separator: ":").compactMap { Int($0) }
        guard time.count == 2 else {
            parts.year = Int(yearOrTime)
            return calendar.date(from: parts)
        }
        parts.hour = time[0]
        parts.minute = time[1]
        let thisYear = calendar.component(.year, from: now)
        let candidates: [Date] = [thisYear - 1, thisYear, thisYear + 1].compactMap { year in
            parts.year = year
            return calendar.date(from: parts)
        }
        return candidates.min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
    }
}

/// Inhaltsverzeichnis eines Archivs, zwischengespeichert bis sich die Datei ändert.
public final class ArchiveCatalog: @unchecked Sendable {
    private let byPath: [String: ArchiveEntry]
    private let byParent: [String: [ArchiveEntry]]

    public init(entries: [ArchiveEntry]) {
        var paths: [String: ArchiveEntry] = [:]
        for entry in entries {
            paths[entry.path] = entry
            // Viele Archive führen Ordner nicht eigens auf.
            var parent = (entry.path as NSString).deletingLastPathComponent
            var raw = entry.rawName
            while !parent.isEmpty, paths[parent] == nil {
                while raw.hasSuffix("/") { raw.removeLast() }
                raw = (raw as NSString).deletingLastPathComponent
                paths[parent] = ArchiveEntry(path: parent, rawName: raw, isDirectory: true, size: 0, modified: nil)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        byPath = paths
        byParent = Dictionary(grouping: paths.values) { ($0.path as NSString).deletingLastPathComponent }
    }

    public func children(of path: String) -> [ArchiveEntry] { byParent[path] ?? [] }
    public func entry(at path: String) -> ArchiveEntry? { byPath[path] }
    public var allEntries: [ArchiveEntry] { byPath.values.sorted { $0.path < $1.path } }

    private struct CacheItem { let stamp: String; let catalog: ArchiveCatalog }
    private static let lock = NSLock()
    private static var cache: [String: CacheItem] = [:]

    public static func load(_ file: URL) throws -> ArchiveCatalog {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.resolvingSymlinksInPath().path)
        let stamp = "\(attributes[.modificationDate] ?? "")-\(attributes[.size] ?? "")"
        lock.lock()
        let hit = cache[file.path]
        lock.unlock()
        if let hit, hit.stamp == stamp { return hit.catalog }

        let output = try ArchiveTool.run(["-t", "-v", "-f", file.path])
        let catalog = ArchiveCatalog(entries: ArchiveListingParser.parse(String(decoding: output, as: UTF8.self)))
        lock.lock()
        if cache.count > 20 { cache.removeAll() }
        cache[file.path] = CacheItem(stamp: stamp, catalog: catalog)
        lock.unlock()
        return catalog
    }
}

public enum ArchiveTool {
    static let executable = URL(fileURLWithPath: "/usr/bin/bsdtar")

    static func run(_ arguments: [String]) throws -> Data {
        let errorFile = try TemporaryStore.makeDirectory().appendingPathComponent("stderr")
        FileManager.default.createFile(atPath: errorFile.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: errorFile.deletingLastPathComponent()) }
        let errorHandle = try FileHandle(forWritingTo: errorFile)
        defer { try? errorHandle.close() }

        let process = Process()
        let output = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = nil
        environment["LC_CTYPE"] = "en_US.UTF-8"   // Umlaute in Dateinamen
        environment["LC_TIME"] = "C"              // englische Monatsnamen für den Parser
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errorHandle
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = (try? String(contentsOf: errorFile, encoding: .utf8)) ?? ""
            throw ArchiveError(explain(detail))
        }
        return data
    }

    static func explain(_ detail: String) -> String {
        let lower = detail.lowercased()
        if lower.contains("passphrase") || lower.contains("encrypt") {
            return "Das Archiv ist passwortgeschützt. Das unterstützt CoFinder noch nicht."
        }
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return "Das Archiv konnte nicht gelesen werden." + (trimmed.isEmpty ? "" : "\n\n" + trimmed)
    }

    /// Entpackt die genannten Pfade (Ordner samt Inhalt) nach `directory` und liefert ihre Zielorte.
    public static func extract(_ paths: [String], from file: URL, to directory: URL) throws -> [URL] {
        let catalog = try ArchiveCatalog.load(file)
        var list = Data()
        for path in paths {
            guard let entry = catalog.entry(at: path) else { throw ArchiveError("„\(path)“ ist nicht im Archiv.") }
            var raw = entry.rawName
            while raw.hasSuffix("/") { raw.removeLast() }
            list.append(contentsOf: Array(escapePattern(raw).utf8))
            list.append(0)
        }
        // Namen per Datei übergeben: So bleiben Umlaute bytegenau, und die Länge ist unbegrenzt.
        let listDirectory = try TemporaryStore.makeDirectory()
        defer { try? FileManager.default.removeItem(at: listDirectory) }
        let listFile = listDirectory.appendingPathComponent("names")
        try list.write(to: listFile)
        _ = try run(["-x", "-f", file.path, "-C", directory.path, "--null", "-T", listFile.path])
        Quarantine.copy(from: file, toTree: directory)
        return paths.map { directory.appendingPathComponent($0) }
    }

    public static func extractAll(from file: URL, to directory: URL) throws {
        _ = try run(["-x", "-f", file.path, "-C", directory.path])
        Quarantine.copy(from: file, toTree: directory)
    }

    /// bsdtar versteht Namen als Suchmuster; Sonderzeichen müssen geschützt werden.
    static func escapePattern(_ name: String) -> String {
        var result = ""
        for character in name {
            if "*?[]\\".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }
}

enum Quarantine {
    static let attribute = "com.apple.quarantine"

    static func copy(from source: URL, toTree root: URL) {
        let length = getxattr(source.path, attribute, nil, 0, 0, 0)
        guard length > 0 else { return }
        var value = [UInt8](repeating: 0, count: length)
        guard getxattr(source.path, attribute, &value, length, 0, 0) == length else { return }
        guard let items = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return }
        for case let item as URL in items {
            if setxattr(item.path, attribute, value, length, 0, XATTR_NOFOLLOW) == 0 { continue }
            // Schreibgeschützte Dateien kurz öffnen, Links dabei nicht verfolgen.
            var info = stat()
            guard lstat(item.path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { continue }
            chmod(item.path, info.st_mode | S_IWUSR)
            _ = setxattr(item.path, attribute, value, length, 0, XATTR_NOFOLLOW)
            chmod(item.path, info.st_mode)
        }
    }
}

/// Zwischenablage für entpackte Dateien. Wird beim Programmstart geleert.
public enum TemporaryStore {
    static let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("CoFinder", isDirectory: true)

    public static func makeDirectory() throws -> URL {
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    public static func clean() { try? FileManager.default.removeItem(at: root) }
}
