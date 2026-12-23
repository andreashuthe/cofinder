import Foundation

// MARK: - Zeilenvergleich

public struct DiffRow: Equatable, Sendable {
    public enum Kind: Sendable { case same, changed, leftOnly, rightOnly }
    public let kind: Kind
    /// Index der Zeile in der linken bzw. rechten Datei, ab 0.
    public let left: Int?
    public let right: Int?
}

public enum LineDiff {
    /// Obergrenze für den genauen Abgleich eines Blocks ohne eindeutige Zeilen.
    private static let exactLimit = 4_000_000

    public static func rows(_ a: [String], _ b: [String]) -> [DiffRow] {
        // Zeilen durch Zahlen ersetzen, damit jeder Vergleich gleich schnell ist.
        var ids: [String: Int] = [:]
        func number(_ line: String) -> Int {
            if let known = ids[line] { return known }
            let next = ids.count
            ids[line] = next
            return next
        }
        let left = a.map(number)
        let right = b.map(number)
        var pairs: [(Int, Int)] = []
        match(left, 0..<left.count, right, 0..<right.count, &pairs)

        var rows: [DiffRow] = []
        var i = 0, j = 0
        func fill(to endLeft: Int, _ endRight: Int) {
            while i < endLeft, j < endRight { rows.append(DiffRow(kind: .changed, left: i, right: j)); i += 1; j += 1 }
            while i < endLeft { rows.append(DiffRow(kind: .leftOnly, left: i, right: nil)); i += 1 }
            while j < endRight { rows.append(DiffRow(kind: .rightOnly, left: nil, right: j)); j += 1 }
        }
        for (x, y) in pairs {
            fill(to: x, y)
            rows.append(DiffRow(kind: .same, left: x, right: y))
            i = x + 1
            j = y + 1
        }
        fill(to: left.count, right.count)
        return rows
    }

    /// Sammelt gleiche Zeilen in aufsteigender Reihenfolge. Zeilen, die auf beiden Seiten genau
    /// einmal vorkommen, dienen als Anker; dazwischen wird abschnittsweise weitergesucht.
    private static func match(_ a: [Int], _ rangeA: Range<Int>, _ b: [Int], _ rangeB: Range<Int>,
                              _ pairs: inout [(Int, Int)]) {
        var startA = rangeA.lowerBound, endA = rangeA.upperBound
        var startB = rangeB.lowerBound, endB = rangeB.upperBound
        while startA < endA, startB < endB, a[startA] == b[startB] {
            pairs.append((startA, startB))
            startA += 1
            startB += 1
        }
        var tail = 0
        while startA < endA, startB < endB, a[endA - 1] == b[endB - 1] {
            endA -= 1
            endB -= 1
            tail += 1
        }
        if startA < endA, startB < endB {
            let anchors = uniqueAnchors(a, startA..<endA, b, startB..<endB)
            if !anchors.isEmpty {
                var fromA = startA, fromB = startB
                for (x, y) in anchors {
                    match(a, fromA..<x, b, fromB..<y, &pairs)
                    pairs.append((x, y))
                    fromA = x + 1
                    fromB = y + 1
                }
                match(a, fromA..<endA, b, fromB..<endB, &pairs)
            } else if (endA - startA) * (endB - startB) <= exactLimit {
                exact(a, startA..<endA, b, startB..<endB, &pairs)
            }
        }
        for offset in 0..<tail { pairs.append((endA + offset, endB + offset)) }
    }

    private static func exact(_ a: [Int], _ rangeA: Range<Int>, _ b: [Int], _ rangeB: Range<Int>,
                              _ pairs: inout [(Int, Int)]) {
        let difference = Array(b[rangeB]).difference(from: Array(a[rangeA]))
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        let keptA = (0..<rangeA.count).filter { !removed.contains($0) }
        let keptB = (0..<rangeB.count).filter { !inserted.contains($0) }
        for (x, y) in zip(keptA, keptB) { pairs.append((rangeA.lowerBound + x, rangeB.lowerBound + y)) }
    }

    private static func uniqueAnchors(_ a: [Int], _ rangeA: Range<Int>, _ b: [Int], _ rangeB: Range<Int>) -> [(Int, Int)] {
        func positions(_ values: [Int], _ range: Range<Int>) -> [Int: Int] {
            var result: [Int: Int] = [:]
            for index in range { result[values[index]] = result[values[index]] == nil ? index : -1 }
            return result
        }
        let inA = positions(a, rangeA)
        let inB = positions(b, rangeB)
        var candidates: [(Int, Int)] = []
        for index in rangeA {
            if inA[a[index]] == index, let other = inB[a[index]], other >= 0 { candidates.append((index, other)) }
        }
        // Längste aufsteigende Teilfolge der rechten Positionen.
        var piles: [Int] = []
        var previous = [Int](repeating: -1, count: candidates.count)
        for index in candidates.indices {
            var low = 0, high = piles.count
            while low < high {
                let middle = (low + high) / 2
                if candidates[piles[middle]].1 < candidates[index].1 { low = middle + 1 } else { high = middle }
            }
            if low > 0 { previous[index] = piles[low - 1] }
            if low == piles.count { piles.append(index) } else { piles[low] = index }
        }
        var result: [(Int, Int)] = []
        var current = piles.last ?? -1
        while current >= 0 {
            result.append(candidates[current])
            current = previous[current]
        }
        return result.reversed()
    }
}

// MARK: - Dateivergleich

public enum FileComparison: Sendable {
    case identical
    case text(left: [String], right: [String], rows: [DiffRow])
    /// Gleicher Text, aber andere Zeilenenden oder Zeichenkodierung.
    case onlyEncoding
    case binary(firstDifference: Int64, leftSize: Int64, rightSize: Int64)
}

public final class CompareToken: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    public init() {}
    public func cancel() { lock.lock(); stopped = true; lock.unlock() }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
}

public enum FileComparer {
    public static let textLimit: Int64 = 20 * 1024 * 1024
    private static let chunk = 1024 * 1024

    public static func compare(_ left: URL, _ right: URL) throws -> FileComparison {
        guard let difference = try firstDifference(left, right) else { return .identical }
        let leftSize = try size(left), rightSize = try size(right)
        let binary = FileComparison.binary(firstDifference: difference, leftSize: leftSize, rightSize: rightSize)
        let isPDF = [left, right].contains { $0.pathExtension.lowercased() == "pdf" }
        guard !isPDF, max(leftSize, rightSize) <= textLimit,
              let a = TextContent.decode(try Data(contentsOf: left)),
              let b = TextContent.decode(try Data(contentsOf: right)) else { return binary }
        let linesA = lines(a), linesB = lines(b)
        let rows = LineDiff.rows(linesA, linesB)
        if rows.allSatisfy({ $0.kind == .same }) { return .onlyEncoding }
        return .text(left: linesA, right: linesB, rows: rows)
    }

    /// Trennt an LF und entfernt CR. Bytes statt Zeichen, weil Swift CRLF als ein einziges Zeichen zählt.
    static func lines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        return Array(text.utf8).split(separator: 10, omittingEmptySubsequences: false).map { line in
            String(decoding: line.last == 13 ? line.dropLast() : line, as: UTF8.self)
        }
    }

    static func size(_ url: URL) throws -> Int64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        return (attributes[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Position des ersten abweichenden Bytes oder `nil` bei gleichem Inhalt.
    static func firstDifference(_ left: URL, _ right: URL, token: CompareToken? = nil) throws -> Int64? {
        let a = try FileHandle(forReadingFrom: left)
        defer { try? a.close() }
        let b = try FileHandle(forReadingFrom: right)
        defer { try? b.close() }
        var position: Int64 = 0
        while true {
            if token?.isCancelled == true { throw CancellationError() }
            let step: (difference: Int64?, done: Bool) = try autoreleasepool {
                let dataA = [UInt8](try a.read(upToCount: chunk) ?? Data())
                let dataB = [UInt8](try b.read(upToCount: chunk) ?? Data())
                if dataA == dataB {
                    position += Int64(dataA.count)
                    return (nil, dataA.isEmpty)
                }
                let common = min(dataA.count, dataB.count)
                let index = (0..<common).first { dataA[$0] != dataB[$0] } ?? common
                return (position + Int64(index), true)
            }
            if step.done { return step.difference }
        }
    }
}

// MARK: - Ordnervergleich

public enum CompareStatus: Sendable {
    case same, different, onlyHere
    /// Nicht lesbar oder nur in iCloud; gilt nicht als gleich.
    case unknown
}

public struct FolderComparison: Sendable {
    public var left: [String: CompareStatus] = [:]
    public var right: [String: CompareStatus] = [:]
}

public enum FolderComparer {
    /// Vergleicht den Inhalt zweier Orte einschließlich Unterordnern. Archive werden dafür entpackt.
    public static func compare(_ left: Location, _ right: Location, includeHidden: Bool,
                               token: CompareToken) throws -> FolderComparison {
        var temporary: [URL] = []
        defer { temporary.forEach { try? FileManager.default.removeItem(at: $0) } }
        func folder(_ location: Location) throws -> URL {
            switch location {
            case .folder(let url):
                return url
            case .archive(let file, let inner, _):
                let directory = try TemporaryStore.makeDirectory()
                temporary.append(directory)
                if inner.isEmpty {
                    try ArchiveTool.extractAll(from: file, to: directory)
                    return directory
                }
                return try ArchiveTool.extract([inner], from: file, to: directory)[0]
            }
        }
        let a = try entries(folder(left), includeHidden)
        let b = try entries(folder(right), includeHidden)
        var result = FolderComparison()
        for (name, url) in a {
            guard let other = b[name] else { result.left[name] = .onlyHere; continue }
            let status = try statusOf(url, other, includeHidden, token)
            result.left[name] = status
            result.right[name] = status
        }
        for name in b.keys where a[name] == nil { result.right[name] = .onlyHere }
        return result
    }

    /// Einheitliche Schreibweise, damit Umlaute aus Archiven und vom Mac zusammenpassen.
    public static func key(_ name: String) -> String { name.precomposedStringWithCanonicalMapping }

    private static func entries(_ folder: URL, _ includeHidden: Bool) throws -> [String: URL] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: nil,
            options: includeHidden ? [] : [.skipsHiddenFiles])
        var result: [String: URL] = [:]
        for url in urls where ![".DS_Store", "__MACOSX"].contains(url.lastPathComponent) {
            result[key(url.lastPathComponent)] = url
        }
        return result
    }

    private static func statusOf(_ a: URL, _ b: URL, _ includeHidden: Bool, _ token: CompareToken) throws -> CompareStatus {
        if token.isCancelled { throw CancellationError() }
        do {
            let manager = FileManager.default
            let infoA = try manager.attributesOfItem(atPath: a.path)
            let infoB = try manager.attributesOfItem(atPath: b.path)
            let type = infoA[.type] as? FileAttributeType
            guard type == infoB[.type] as? FileAttributeType else { return .different }
            if type == .typeSymbolicLink {
                let targetA = try manager.destinationOfSymbolicLink(atPath: a.path)
                return targetA == (try manager.destinationOfSymbolicLink(atPath: b.path)) ? .same : .different
            }
            if type == .typeDirectory {
                let childrenA = try entries(a, includeHidden), childrenB = try entries(b, includeHidden)
                guard Set(childrenA.keys) == Set(childrenB.keys) else { return .different }
                var result = CompareStatus.same
                for (name, child) in childrenA {
                    guard let other = childrenB[name] else { return .different }
                    let status = try statusOf(child, other, includeHidden, token)
                    if status == .different { return .different }
                    if status == .unknown { result = .unknown }
                }
                return result
            }
            guard type == .typeRegular else { return .unknown }
            guard (infoA[.size] as? NSNumber)?.int64Value == (infoB[.size] as? NSNumber)?.int64Value else { return .different }
            if ContentSearch.isOnlyInCloud(a) || ContentSearch.isOnlyInCloud(b) { return .unknown }
            return try FileComparer.firstDifference(a, b, token: token) == nil ? .same : .different
        } catch let error as CancellationError {
            throw error
        } catch {
            return .unknown
        }
    }
}
