import Testing
import Foundation
@testable import Tipmark

struct ZipLimitTests {
    @Test func anArchiveBiggerThanTheRoomWritesNothing() throws {
        let dir = tempDir(), z = tempDir().appending(path: "x.zip"), hundred = Data(repeating: 7, count: 100)
        try Zip.write([("a", hundred), ("b", hundred), ("c", hundred)]).write(to: z)
        #expect(throws: ZipError.noRoom) { try Zip.unpack(z, into: dir, room: 3 * 4196 - 1) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        try Zip.unpack(z, into: dir, room: 3 * 4196)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 3)
    }
    /// Pochi byte che dichiarano 9 GB in tre file da 3.
    @Test func aCraftedArchiveIsRefusedBeforeWriting() throws {
        let dir = tempDir(), z = tempDir().appending(path: "x.zip")
        var d = Zip.write([("a", Data()), ("b", Data()), ("c", Data())]), from = d.startIndex
        while let r = d.range(of: Data([0x50, 0x4b, 1, 2]), in: from..<d.endIndex) {
            d.replaceSubrange((r.lowerBound + 24)..<(r.lowerBound + 28), with: withUnsafeBytes(of: UInt32(3 << 30).littleEndian) { Data($0) }); from = r.upperBound
        }
        try d.write(to: z)
        for to in [dir, nil] { #expect(throws: ZipError.tooBig) { try Zip.unpack(z, into: to) } }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }
    /// File vuoti in cartelle profonde: dichiarano zero byte ma riempirebbero il disco di cartelle.
    @Test func emptyFilesInDeepFoldersCountToo() throws {
        let dir = tempDir(), z = tempDir().appending(path: "x.zip"), deep = String(repeating: "a/", count: 400)
        try Zip.write((0..<6000).map { ("\($0)/\(deep)f", Data()) }).write(to: z)
        #expect(throws: ZipError.tooBig) { try Zip.unpack(z, into: dir) }
        try Zip.write([("a", Data())]).write(to: z)
        for room in [0, -1] { #expect(throws: ZipError.noRoom) { try Zip.unpack(z, into: dir, room: room) } }
        try Zip.write([("a", Data()), (String(repeating: "a", count: 1025), Data())]).write(to: z)
        #expect(throws: ZipError.broken) { try Zip.unpack(z, into: dir) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }
    /// Il primo file è buono, il guasto viene dopo: non si scrive nemmeno il primo.
    @Test func aBadIndexWritesNothing() throws {
        let dir = tempDir(), z = tempDir().appending(path: "x.zip"), good = Zip.write([("a", Data("x".utf8)), ("b", Data("y".utf8))])
        let second = try #require(good.range(of: Data([0x50, 0x4b, 1, 2]), options: .backwards)).lowerBound, end = good.count - 22
        func check(_ e: ZipError, _ change: (inout Data) -> Void) throws {
            var d = good; change(&d); try d.write(to: z)
            #expect(throws: e) { try Zip.unpack(z, into: dir) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        }
        try check(.tooBig) { $0.replaceSubrange((second + 24)..<(second + 28), with: Data(repeating: 0xff, count: 4)) }
        try check(.broken) { $0[second] = 0 }
        try check(.broken) { $0[end + 10] = 1 }
    }
    @Test func clearingTheExportsAlsoRemovesLeftovers() async throws {
        let root = tempDir(), f = root.appending(path: "Esporta"), fm = FileManager.default
        for d in ["Esporta/x", "Esporta.vecchia/y"] { try fm.createDirectory(at: root.appending(path: d), withIntermediateDirectories: true) }
        let t = Exporter.clear(f)
        #expect(!fm.fileExists(atPath: f.path))
        await t.value
        #expect(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
    }
}
