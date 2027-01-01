import Testing
import Foundation
@testable import Tipmark

@MainActor struct LibraryTests {
    let lib: Library
    init() throws { lib = try Library(root: tempDir()) }
    func folder(_ n: String, in p: UUID? = nil) throws -> UUID { try lib.create(.folder, name: n, in: p).id }
    func note(_ n: String, in p: UUID? = nil) throws -> UUID { try lib.create(.note, name: n, in: p).id }

    @Test func foldersNestWithoutLimit() throws {
        var p: UUID?; for i in 0..<50 { p = try folder("\(i)", in: p) }
        #expect(lib.ancestors(of: p!).count == 49)
    }
    @Test func cannotMoveIntoOwnDescendant() throws {
        let a = try folder("a"), b = try folder("b", in: a), c = try folder("c", in: b)
        #expect(throws: LibraryError.intoItself) { try lib.move(a, to: c) }
        #expect(throws: LibraryError.intoItself) { try lib.move(a, to: a) }
        #expect(lib.children(of: nil).map(\.id) == [a])
    }
    @Test func duplicateFolderCopiesTree() throws {
        let a = try folder("Scuola"), b = try folder("Mate", in: a), n = try note("Limiti", in: b)
        let d = try lib.duplicate(a)
        let b2 = try #require(lib.children(of: d.id).first), n2 = try #require(lib.children(of: b2.id).first)
        #expect(d.name == "Scuola copia"); #expect(b2.name == "Mate"); #expect(n2.name == "Limiti"); #expect(n2.id != n)
        #expect(try lib.package(n2.id).content() == lib.package(n).content())
    }
    @Test func trashHidesSubtreeAndRestoreBringsItBack() throws {
        let a = try folder("a"), n = try note("n", in: a)
        try lib.trash(a)
        #expect(lib.children(of: nil).isEmpty); #expect(lib.alive.isEmpty); #expect(lib.trashed.map(\.id) == [a])
        try lib.restore(a)
        #expect(lib.children(of: a).map(\.id) == [n])
    }
    @Test func restoreWithoutParentGoesToRoot() throws {
        let a = try folder("a"), n = try note("n", in: a)
        try lib.trash(n); try lib.trash(a); try lib.restore(n)
        #expect(lib.children(of: nil).map(\.id) == [n])
    }
    @Test func purgeAfter30Days() throws {
        let a = try folder("a"), n = try note("n", in: a); try lib.trash(a)
        try lib.purge(now: .now + 29 * 86400); #expect(lib.items.count == 2)
        try lib.purge(now: .now + 31 * 86400); #expect(lib.items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: lib.package(n).url.path))
    }
    @Test func orphanAndCycleAreShownAtRoot() throws {
        let n = try note("orfana"); try lib.update(n) { $0.parent = UUID() }
        let a = try folder("a"), b = try folder("b", in: a); try lib.update(a) { $0.parent = b }
        #expect(Set(lib.children(of: nil).map(\.id)).isSuperset(of: [n, a]))
    }
    @Test func reloadFromDiskGivesSameItems() throws {
        let a = try folder("a"); _ = try note("n", in: a); try lib.rename(a, "  Matematica ")
        let again = try Library(root: lib.root)
        #expect(again.items.keys == lib.items.keys); #expect(again.items[a]?.name == "Matematica"); #expect(again.unreadable.isEmpty)
    }
    @Test func unreadablePackageIsReported() throws {
        let n = try note("n"); try Data("x".utf8).write(to: lib.package(n).url.appending(path: "meta.json"))
        try lib.reload(); #expect(lib.unreadable.count == 1)
    }
    @Test func deletingAFolderKeepsWhatIsInsideATrashedSubfolder() throws {
        let f = try folder("F"), s = try lib.create(.folder, name: "S", in: f).id, x = try note("X", in: s), y = try note("Y", in: f)
        try lib.trash(s); try lib.trash(f); try lib.deleteForever(f)
        #expect(lib.items[y] == nil)
        try lib.restore(s)
        #expect(lib.children(of: s).map(\.id) == [x])
    }
}
