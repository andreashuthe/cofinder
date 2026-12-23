import XCTest
@testable import CoFinderCore

final class CoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws { directory = try TemporaryStore.makeDirectory() }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func write(_ path: String, _ text: String) throws -> URL {
        let url = directory.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Packt `quelle/` als zip und liefert die Archivdatei.
    private func makeArchive() throws -> URL {
        _ = try write("quelle/Grüße [1].txt", "Hallo\nWelt der Umlaute")
        _ = try write("quelle/tief/b.txt", "nichts")
        let archive = directory.appendingPathComponent("test.zip")
        _ = try ArchiveTool.run(["-a", "-c", "-f", archive.path, "-C", directory.appendingPathComponent("quelle").path, "."])
        return archive
    }

    func testParserReadsBothDateFormats() {
        let text = """
        -rw-r--r--  0 501    20         12 Dec 22 11:16 ./a b.txt
        drwxr-xr-x  0 max muster staff   0 Jan  3  2020 ordner/
        lrwxr-xr-x  0 501    20          0 Jan  3  2020 link -> a b.txt
        """
        let entries = ArchiveListingParser.parse(text)
        XCTAssertEqual(entries.map(\.path), ["a b.txt", "ordner", "link"])
        XCTAssertEqual(entries[0].size, 12)
        XCTAssertTrue(entries[1].isDirectory)
        XCTAssertEqual(Calendar(identifier: .gregorian).component(.year, from: entries[1].modified!), 2020)
    }

    func testHistoryGoesBackAndForward() {
        let (a, b, c) = (Location.at(URL(fileURLWithPath: "/a")), Location.at(URL(fileURLWithPath: "/b")), Location.at(URL(fileURLWithPath: "/c")))
        var tab = BrowserTab(a)
        tab.move(to: b, .new)
        tab.move(to: b, .new)
        XCTAssertEqual(tab.back, [a])
        tab.move(to: a, .back)
        XCTAssertEqual(tab.forward, [b])
        tab.move(to: b, .forward)
        XCTAssertEqual(tab.back, [a])
        tab.move(to: a, .back)
        tab.move(to: c, .new)
        XCTAssertTrue(tab.forward.isEmpty)
    }

    func testClosingTabsKeepsCurrentTab() {
        var list = TabList(start: .at(URL(fileURLWithPath: "/a")))
        list.close(at: 0)
        XCTAssertEqual(list.tabs.count, 1)
        list.openNew()
        list.openNew()
        list.current.move(to: .at(URL(fileURLWithPath: "/ziel")), .new)
        list.close(at: 0)
        XCTAssertEqual(list.index, 1)
        XCTAssertEqual(list.current.location.displayPath, "/ziel")
        list.close(at: 1)
        XCTAssertEqual(list.index, 0)
    }

    func testOrderPutsFoldersFirstAndFallsBackToName() {
        func node(_ name: String, folder: Bool = false, size: Int64? = nil) -> FileNode {
            FileNode(name: name, container: .at(URL(fileURLWithPath: "/")), url: nil, archivePath: nil,
                     isDirectory: folder, isPackage: false, size: size, modified: nil, kind: "")
        }
        let nodes = [node("b10", size: 5), node("b2", size: 5), node("a", size: 9), node("z", folder: true)]
        let order = NodeOrder(column: "size", ascending: false, foldersFirst: true)
        XCTAssertEqual(order.sorted(nodes).map(\.name), ["z", "a", "b2", "b10"])
    }

    func testTagsWithAndWithoutColor() {
        XCTAssertEqual(FileDetails.parseTag("Wichtig\n6"), FileTag(name: "Wichtig", color: 6))
        XCTAssertEqual(FileDetails.parseTag("Privat"), FileTag(name: "Privat", color: 0))
    }

    func testUnescape() {
        XCTAssertEqual(ArchiveListingParser.unescape("Gr\\303\\274n\\\\x"), "Grün\\x")
    }

    func testCatalogAddsMissingFolders() {
        let entry = ArchiveEntry(path: "a/b/c.txt", rawName: "./a/b/c.txt", isDirectory: false, size: 1, modified: nil)
        let catalog = ArchiveCatalog(entries: [entry])
        XCTAssertEqual(catalog.children(of: "").map(\.path), ["a"])
        XCTAssertEqual(catalog.entry(at: "a/b")?.rawName, "./a/b")
    }

    func testListAndExtractArchive() throws {
        let archive = try makeArchive()
        let nodes = try DirectoryLister.list(.archive(file: archive, inner: "", origin: .at(directory)), showHidden: false)
        XCTAssertEqual(nodes.count, 2)
        let path = try XCTUnwrap(nodes.first { !$0.isDirectory }?.archivePath)
        let output = try TemporaryStore.makeDirectory()
        let file = try ArchiveTool.extract([path], from: archive, to: output)[0]
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Hallo\nWelt der Umlaute")
    }

    func testSearchFindsContentInArchive() throws {
        _ = try makeArchive()
        let query = SearchQuery(root: .at(directory), namePattern: "*.txt", text: "umlaute", caseSensitive: false,
                                includeArchives: true, includeHidden: false)
        let hits = Collector()
        ContentSearch(query).run { batch, _ in hits.items += batch }
        XCTAssertEqual(hits.items.count, 2)
        XCTAssertTrue(hits.items.allSatisfy { $0.line == 2 })
        XCTAssertTrue(hits.items.contains { $0.container.isArchive })
    }

    func testNamePattern() {
        XCTAssertTrue(NamePattern.matches("Bild.PNG", pattern: "*.jpg;*.png"))
        XCTAssertTrue(NamePattern.matches("Rechnung.pdf", pattern: "rech"))
        XCTAssertFalse(NamePattern.matches("a.txt", pattern: "*.md"))
    }

    func testTransferRefusesDangerousTargets() throws {
        _ = try write("a/a/x.txt", "x")
        let outer = directory.appendingPathComponent("a")
        XCTAssertNotNil(FileTransfer.problem(source: outer, directory: outer.appendingPathComponent("a")))
        XCTAssertNotNil(FileTransfer.problem(source: outer.appendingPathComponent("a"), directory: directory))
        XCTAssertNil(FileTransfer.problem(source: outer.appendingPathComponent("a/x.txt"), directory: directory))
    }

    func testLineDiffAlignsInsertedAndChangedLines() {
        let rows = LineDiff.rows(["a", "b", "c", "d"], ["a", "x", "b", "c", "D"])
        XCTAssertEqual(rows.map(\.kind), [.same, .rightOnly, .same, .same, .changed])
        XCTAssertEqual(LineDiff.rows([], ["a"]).map(\.kind), [.rightOnly])
    }

    func testLineDiffKeepsEveryLineInOrder() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let a = (0..<Int.random(in: 0...30, using: &generator)).map { _ in String(Int.random(in: 0...12)) }
            let b = (0..<Int.random(in: 0...30, using: &generator)).map { _ in String(Int.random(in: 0...12)) }
            let rows = LineDiff.rows(a, b)
            XCTAssertEqual(rows.compactMap(\.left), Array(a.indices))
            XCTAssertEqual(rows.compactMap(\.right), Array(b.indices))
            for row in rows where row.kind == .same { XCTAssertEqual(a[row.left!], b[row.right!]) }
        }
    }

    func testCompareRecognizesLineEndings() throws {
        let unix = try write("unix.txt", "a\nb\n")
        let windows = try write("windows.txt", "a\r\nb\r\n")
        guard case .onlyEncoding = try FileComparer.compare(unix, windows) else { return XCTFail("Zeilenenden nicht erkannt") }
        guard case .identical = try FileComparer.compare(unix, unix) else { return XCTFail("Gleichheit nicht erkannt") }
    }

    func testFolderCompareLooksIntoSubfolders() throws {
        for side in ["l", "r"] {
            _ = try write("\(side)/gleich.txt", "1")
            _ = try write("\(side)/tief/x.txt", side)
        }
        _ = try write("l/neu.txt", "1")
        let result = try FolderComparer.compare(.at(directory.appendingPathComponent("l")), .at(directory.appendingPathComponent("r")),
                                                includeHidden: false, token: CompareToken())
        XCTAssertEqual(result.left["gleich.txt"], .same)
        XCTAssertEqual(result.left["tief"], .different)
        XCTAssertEqual(result.left["neu.txt"], .onlyHere)
        XCTAssertNil(result.right["neu.txt"])
    }

    func testCopyKeepsBoth() throws {
        let source = try write("von/x.txt", "neu")
        _ = try write("nach/x.txt", "alt")
        let target = directory.appendingPathComponent("nach")
        let result = try FileTransfer.transfer(source, to: target, move: false, onConflict: .keepBoth)
        XCTAssertEqual(result?.lastPathComponent, "x 2.txt")
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("x.txt"), encoding: .utf8), "alt")
    }
}

private final class Collector: @unchecked Sendable { var items: [SearchHit] = [] }
