import Foundation

public enum ConflictChoice: Sendable { case replace, keepBoth, skip }

public enum FileTransfer {
    /// Wie `fileExists`, erkennt aber auch defekte symbolische Links.
    public static func itemExists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    static func canonical(_ url: URL) -> String {
        // Den letzten Bestandteil nicht auflösen: Ein Link ist selbst das Objekt.
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        return (parent as NSString).appendingPathComponent(url.lastPathComponent)
            .precomposedStringWithCanonicalMapping.lowercased()
    }

    public static func isSame(_ a: URL, _ b: URL) -> Bool { canonical(a) == canonical(b) }

    public static func isInside(_ child: URL, _ parent: URL) -> Bool {
        let base = canonical(parent)
        return canonical(child).hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }

    /// `nil`, wenn die Übertragung möglich ist, sonst der Grund.
    public static func problem(source: URL, directory: URL) -> String? {
        let name = source.lastPathComponent
        let destination = URL(fileURLWithPath: directory.resolvingSymlinksInPath().path, isDirectory: true)
        if isSame(source, destination) || isInside(destination, source) {
            return "„\(name)“ kann nicht in sich selbst abgelegt werden."
        }
        let target = destination.appendingPathComponent(name)
        if !isSame(source, target), isInside(source, target) {
            return "„\(name)“ würde den Ordner ersetzen, in dem es selbst liegt."
        }
        return nil
    }

    public static func freeName(for url: URL) -> URL {
        guard itemExists(url) else { return url }
        let directory = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        var number = 2
        while true {
            let name = ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)"
            let candidate = directory.appendingPathComponent(name)
            if !itemExists(candidate) { return candidate }
            number += 1
        }
    }

    /// Kopiert oder bewegt ein Objekt. Beim Ersetzen kommt die alte Fassung in den Papierkorb,
    /// und zwar erst, wenn die neue vollständig im Zielordner liegt.
    @discardableResult
    public static func transfer(_ source: URL, to directory: URL, move: Bool, onConflict: ConflictChoice) throws -> URL? {
        if let reason = problem(source: source, directory: directory) { throw ArchiveError(reason) }
        let manager = FileManager.default
        var target = directory.appendingPathComponent(source.lastPathComponent)

        if itemExists(target) {
            if isSame(source, target) {
                if move { return nil }
                target = freeName(for: target)
            } else {
                switch onConflict {
                case .skip: return nil
                case .keepBoth: target = freeName(for: target)
                case .replace:
                    let staging = directory.appendingPathComponent(".cofinder-\(UUID().uuidString)")
                    do {
                        if move { try manager.moveItem(at: source, to: staging) }
                        else { try manager.copyItem(at: source, to: staging) }
                    } catch {
                        if !move || itemExists(source) { try? manager.removeItem(at: staging) }
                        throw error
                    }
                    do {
                        try manager.trashItem(at: target, resultingItemURL: nil)
                        try manager.moveItem(at: staging, to: target)
                    } catch {
                        if move { try manager.moveItem(at: staging, to: source) }
                        else { try? manager.removeItem(at: staging) }
                        throw error
                    }
                    return target
                }
            }
        }
        if move { try manager.moveItem(at: source, to: target) }
        else { try manager.copyItem(at: source, to: target) }
        return target
    }
}
