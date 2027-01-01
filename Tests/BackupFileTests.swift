import Testing
import Foundation
@testable import Tipmark

@MainActor struct BackupFileTests {
    private func library() throws -> Library {
        let l = try Library(root: tempDir()); var c = NoteContent(); c.blocks = [Block(kind: .paragraph, text: "ciao")]
        try l.create(.document, name: "Però: è qui", in: nil, content: c); try l.create(.file, name: "dati.csv", in: nil, original: (Data(repeating: 7, count: 700_000), "csv")); return l
    }
    @Test func aBackupFileComesBackWhole() async throws {
        let l = try library(), new = try Library(root: tempDir()), (zip, damaged) = try await BackupJob.pack(l.root)
        defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
        #expect(damaged == 0 && BackupJob.date(String(zip.lastPathComponent.dropLast(4))) != nil)
        #expect(try BackupJob.unpack(zip, into: new.root) == .init(added: 2)); try new.reload()
        #expect(new.items == l.items)
        // Troncato o con il nome di un file cambiato: rifiutato, senza toccare la libreria.
        let d = try Data(contentsOf: zip), bad = tempDir().appending(path: "x.zip"); var flipped = d; flipped[try #require(d.range(of: Data([0x50, 0x4b, 1, 2]))).lowerBound + 46] ^= 1
        let empty = try Library(root: tempDir())
        for x in [d.prefix(d.count / 2), flipped, Data(), Data("ciao".utf8)] { try x.write(to: bad); #expect(throws: (any Error).self) { try BackupJob.unpack(bad, into: empty.root) } }
        try empty.reload(); #expect(empty.items.isEmpty)
    }
    /// Qualunque byte si rovini, o l'archivio è rifiutato o i file escono identici: mai uno in meno o con un altro nome.
    @Test func noDamagedByteGoesUnnoticed() throws {
        let from = tempDir(), z = tempDir().appending(path: "x.zip"), files = ["a/uno.txt": Data("ciao".utf8), "a/due.bin": Data(repeating: 7, count: 300)]
        try FileManager.default.createDirectory(at: from.appending(path: "a"), withIntermediateDirectories: true)
        for (n, d) in files { try d.write(to: from.appending(path: n)) }
        NSFileCoordinator().coordinate(readingItemAt: from.appending(path: "a"), options: .forUploading, error: nil) { try? FileManager.default.copyItem(at: $0, to: z) }
        let good = try Data(contentsOf: z)
        func open(_ d: Data) throws -> [String: Data] {
            let to = tempDir(); defer { try? FileManager.default.removeItem(at: to) }
            try d.write(to: z); try Zip.unpack(z, into: to)
            return try FileManager.default.subpathsOfDirectory(atPath: to.path).reduce(into: [:]) { r, n in let u = to.appending(path: n); if !u.hasDirectoryPath, let d = try? Data(contentsOf: u) { r[n] = d } }
        }
        #expect(try open(good) == files)
        for i in good.indices { for mask in [1, 2, 0xff] as [UInt8] {
            var d = good; d[i] ^= mask
            if let r = try? open(d) { #expect(r == files, "byte \(i) di \(good.count)") }
        } }
    }
    @Test func anArchiveCannotWriteOutside() throws {
        let dir = tempDir(), z = tempDir().appending(path: "x.zip")
        for name in ["../fuori.txt", "/tmp/fuori.txt", "a/../../fuori.txt", "a//b", ""] {
            try Zip.write([(name, Data("x".utf8))]).write(to: z); #expect(throws: ZipError.self, "\(name)") { try Zip.unpack(z, into: dir) }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        try Zip.write([("a/b.txt", Data("x".utf8))]).write(to: z); try Zip.unpack(z, into: dir)
        #expect(try Data(contentsOf: dir.appending(path: "a/b.txt")) == Data("x".utf8))
    }
}
