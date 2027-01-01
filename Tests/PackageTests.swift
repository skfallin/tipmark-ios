import Testing
import Foundation
@testable import Tipmark

func tempDir() -> URL {
    let u = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

struct PackageTests {
    let p: Package
    let item = Item(kind: .note, name: "Limiti")
    init() throws { p = Package(url: tempDir().appending(path: "a.tipmark")); try p.create(item, content: NoteContent()) }

    @Test func roundTrip() throws {
        var c = NoteContent(layout: .paged)
        let b = try p.put(Data("foto".utf8), ext: "png")
        c.objects = [CanvasObject(layer: c.activeLayer, frame: CGRect(x: 1, y: 2, width: 3, height: 4), kind: .image(b)),
                     CanvasObject(layer: c.activeLayer, frame: .zero, kind: .tape(color: "#FF0000", revealed: true))]
        try p.write(content: c)
        #expect(try p.content() == c); #expect(try p.item().name == "Limiti"); #expect(try p.data(b) == Data("foto".utf8))
    }
    @Test func interruptedWriteKeepsOld() throws {
        let old = try p.content()
        var q = p; q.writer = { d, u in try d.prefix(d.count / 2).write(to: u) }
        var c = old; c.pins = [Pin(point: .zero, zoom: 1)]
        #expect(throws: (any Error).self) { try q.write(content: c) }
        #expect(try p.content() == old)
    }
    @Test func fullDiskKeepsOld() throws {
        let old = try p.content()
        var q = p; q.writer = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        #expect(throws: CocoaError.self) { try q.write(content: NoteContent()) }
        #expect(throws: CocoaError.self) { try q.put(Data([1]), ext: "x") }
        #expect(try p.content() == old)
    }
    @Test func newerFormatIsReadOnly() throws {
        var c = try p.content(); c.format = 99
        try JSONEncoder.tipmark.encode(c).write(to: p.url.appending(path: "content.json"))
        #expect(try p.content().format == 99)
        #expect(throws: PackageError.newerFormat) { try p.write(content: NoteContent()) }
        #expect(throws: PackageError.newerFormat) { try p.write(item: item) }
        #expect(throws: PackageError.newerFormat) { try p.restore(.now) }
    }
    @Test func sameBlobStoredOnce() throws {
        let a = try p.put(Data("x".utf8), ext: "png"), b = try p.put(Data("x".utf8), ext: "png")
        #expect(a == b); #expect(try p.blobNames().count == 1)
    }
    @Test func policyKeepsAllFor24hThenDailyThenMonthly() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .gmt
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12))!
        func ago(_ h: Double) -> Date { now.addingTimeInterval(-h * 3600) }
        let recent = [ago(1), ago(1.1), ago(23)]
        let day = [ago(24 * 5), ago(24 * 5 + 2)], month = [ago(24 * 60), ago(24 * 63)]
        let k = VersionPolicy.keep(recent + day + month, now: now, calendar: cal)
        #expect(k == Set(recent + [day[0], month[0]]))
    }
    @Test func restoreCreatesNewVersion() throws {
        let t = Date(timeIntervalSince1970: 1_790_000_000)
        var c = try p.content(); c.pins = [Pin(name: "uno", point: .zero, zoom: 1)]; try p.write(content: c); try p.snapshot(now: t)
        c.pins = [Pin(name: "due", point: .zero, zoom: 1)]; try p.write(content: c); try p.snapshot(now: t + 60)
        try p.restore(t, now: t + 120)
        #expect(try p.content().pins.first?.name == "uno")
        #expect(try p.versions().count == 3)
        #expect(try p.version(t + 60).pins.first?.name == "due")
    }
    @Test func snapshotOfUnchangedContentIsSkipped() throws {
        let t = Date(timeIntervalSince1970: 1_790_000_000)
        try p.snapshot(now: t); try p.snapshot(now: t + 60)
        #expect(try p.versions().count == 1)
    }
    @Test func garbageKeepsBlobsUsedByVersions() throws {
        let used = try p.put(Data("vecchio".utf8), ext: "drawing"), junk = try p.put(Data("niente".utf8), ext: "drawing")
        var c = try p.content(); c.layers[0].drawing = used; try p.write(content: c); try p.snapshot(now: .now)
        c.layers[0].drawing = nil; try p.write(content: c)
        try p.collectGarbage(now: .now)
        #expect(try p.blobNames().contains(junk), "i file recenti non si toccano")
        try p.collectGarbage(now: .now + 2 * 86400)
        #expect(try p.blobNames() == [used])
    }
    @Test func garbageStopsIfAVersionIsUnreadable() throws {
        let b = try p.put(Data("a".utf8), ext: "drawing"); try p.snapshot(now: .now)
        try Data("rotto".utf8).write(to: p.url.appending(path: "versions/1.json"))
        #expect(throws: (any Error).self) { try p.collectGarbage(now: .now + 2 * 86400) }
        #expect(try p.blobNames() == [b])
    }
    @Test func missingBlobKeepsReference() throws {
        let b = try p.put(Data("d".utf8), ext: "drawing")
        var c = try p.content(); c.layers[0].drawing = b; try p.write(content: c)
        try FileManager.default.removeItem(at: p.url.appending(path: "blobs/\(b)"))
        #expect(throws: PackageError.missing(b)) { try p.data(b) }
        #expect(try p.content().layers[0].drawing == b)
    }
    @Test func corruptBlobIsReported() throws {
        let b = try p.put(Data("d".utf8), ext: "drawing")
        try Data("altro".utf8).write(to: p.url.appending(path: "blobs/\(b)"))
        #expect(throws: PackageError.corrupt(b)) { try p.data(b) }
    }
    @Test func blobNameCannotEscapePackage() throws {
        let h = Package.hash(Data("d".utf8))
        for id in ["../meta.json", "", ".", "..", "/", ".\u{301}", "foto.png", h + "/../../meta.json", h + "/\u{301}x", h + ".p\0ng", h.uppercased()] {
            #expect(throws: PackageError.corrupt(id)) { try p.blobURL(id) }
        }
        #expect(throws: (any Error).self) { try p.put(Data("d".utf8), ext: "a/b") }
        let b = try p.put(Data("d".utf8), ext: "drawing"); #expect(try p.data(b) == Data("d".utf8))
        try Data("x".utf8).write(to: p.url.appending(path: "blobs/estraneo.txt")); #expect(try p.blobNames() == [b])
    }
    @Test func strayFilesAreIgnoredAndConflictCopiesCollected() throws {
        let b = try p.put(Data("d".utf8), ext: "drawing"), twin = Package.hash(Data("d".utf8)) + " 2.drawing", blobs = p.url.appending(path: "blobs")
        var c = try p.content(); c.layers[0].drawing = b; try p.write(content: c)
        try Data("d".utf8).write(to: blobs.appending(path: twin)); try Data("x".utf8).write(to: blobs.appending(path: "estraneo.txt"))
        #expect(p.isWhole)
        let q = Package(url: p.url.deletingLastPathComponent().appending(path: "\(UUID()).tipmark")); defer { try? FileManager.default.removeItem(at: q.url) }
        try q.receive(p, exact: true); #expect(try q.data(b) == Data("d".utf8)); #expect(!FileManager.default.fileExists(atPath: q.url.appending(path: "blobs/estraneo.txt").path))
        try p.collectGarbage(now: .now + 2 * 86400)
        #expect(try p.blobNames() == [b]); #expect(FileManager.default.fileExists(atPath: blobs.appending(path: "estraneo.txt").path))
    }
    @Test func textCacheStaysInItsFolder() async throws {
        let outside = URL.cachesDirectory.appending(path: "fuori-\(UUID()).json"); defer { try? FileManager.default.removeItem(at: outside) }
        try FileManager.default.createDirectory(at: OCR.folder, withIntermediateDirectories: true)
        try JSONEncoder().encode([OCRLine(text: "segreto", box: .zero)]).write(to: outside)
        #expect(await OCR.lines("../" + outside.deletingPathExtension().lastPathComponent, image: { nil }).isEmpty)
    }
}
