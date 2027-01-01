import Testing
import Foundation
@testable import Tipmark

struct ZipLimitTests {
    @Test func anArchiveBiggerThanTheRoomWritesNothing() throws {
        let dir = tempDir(), z = tempDir().appending(path: "x.zip"), hundred = Data(repeating: 7, count: 100)
        try Zip.write([("a", hundred), ("b", hundred), ("c", hundred)]).write(to: z)
        #expect(throws: ZipError.noRoom) { try Zip.unpack(z, into: dir, room: 299) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        try Zip.unpack(z, into: dir, room: 300)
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
}
