import Testing
import UIKit
@testable import Tipmark

@MainActor struct ConflictTests {
    private struct Phone { let library: Library, sync: CloudSync }
    private func phone(_ cloud: URL?, writer: (@Sendable (Data, URL) throws -> Void)? = nil) throws -> Phone {
        let l = try Library(root: tempDir()), d = UserDefaults(suiteName: UUID().uuidString)!
        return Phone(library: l, sync: CloudSync(library: l, state: tempDir().appending(path: "stato.json"), defaults: d, container: { cloud }, writer: writer ?? Package.diskWrite))
    }
    private func text(_ t: String) -> NoteContent { var c = NoteContent(); c.blocks = [Block(kind: .paragraph, text: t)]; return c }
    private func said(_ l: Library, _ id: UUID) throws -> String? { try l.package(id).content().blocks.first?.text }

    @Test func enableCopiesThenSwitches() async throws {
        let cloud = tempDir(), a = try phone(cloud)
        let i = try a.library.create(.document, name: "Uno", in: nil, content: text("ciao"))
        let blob = try a.library.package(i.id).put(solid(.red), ext: "png")
        #expect(!a.sync.active)
        await a.sync.enable()
        #expect(a.sync.active)
        #expect(try Package(url: cloud.appending(path: "\(i.id.uuidString).tipmark")).data(blob) == a.library.package(i.id).data(blob))
        // Un secondo telefono riceve tutto, senza ricaricare niente al giro dopo.
        let b = try phone(cloud)
        await b.sync.enable()
        #expect(try b.library.items[i.id]?.name == "Uno" && said(b.library, i.id) == "ciao")
        try a.library.update(i.id) { $0.opened = .now }
        await a.sync.now()
        #expect(a.sync.report.sent == 0 && a.sync.report.received == 0)
    }

    @Test func failedCopyLeavesLocal() async throws {
        struct Full: Error {}
        let a = try phone(tempDir()) { _, _ in throw Full() }
        let i = try a.library.create(.document, name: "Uno", in: nil, content: text("ciao"))
        await a.sync.enable()
        #expect(!a.sync.active && a.sync.failure != nil)
        #expect(try said(a.library, i.id) == "ciao")
        let none = try phone(nil)
        await none.sync.enable()
        #expect(!none.sync.active && none.sync.failure != nil)
    }

    @Test func conflictKeepsBoth() async throws {
        let cloud = tempDir(), a = try phone(cloud), b = try phone(cloud)
        let i = try a.library.create(.document, name: "Nome", in: nil, content: text("base"))
        await a.sync.enable(); await b.sync.enable()
        try a.library.package(i.id).write(content: text("da A")); try b.library.package(i.id).write(content: text("da B"))
        await a.sync.now(); await b.sync.now()
        #expect(b.sync.report.conflicts == 1)
        let copy = try #require(b.library.items.values.first { $0.name == "Nome (copia in conflitto)" })
        #expect(try said(b.library, i.id) == "da B" && said(b.library, copy.id) == "da A")
        await b.sync.now(); await a.sync.now()
        #expect(a.library.items.count == 2)
        #expect(try said(a.library, i.id) == "da B" && said(a.library, copy.id) == "da A")
    }

    /// Chi elimina una cartella bloccata non sblocca il lavoro nuovo che un altro telefono ci aveva messo dentro.
    @Test func deletedFolderKeepsTheLock() async throws {
        let cloud = tempDir(), a = try phone(cloud), b = try phone(cloud)
        let f = try a.library.create(.folder, name: "Diario", in: nil), sub = try a.library.create(.folder, name: "Dentro", in: f.id)
        let n = try a.library.create(.document, name: "Nota", in: sub.id, content: text("x"))
        try a.library.update(f.id) { $0.locked = true }
        await a.sync.enable(); await b.sync.enable()
        try a.library.package(n.id).write(content: text("lavoro nuovo"))
        try b.library.deleteForever(f.id)
        await b.sync.now(); await a.sync.now(); await b.sync.now()
        #expect(a.library.items[f.id] == nil && a.library.items[sub.id] == nil)
        #expect(a.library.items[n.id].map(a.library.isLocked) == true && b.library.items[n.id].map(b.library.isLocked) == true)
    }
    @Test func deletionsTravelButNeverOverNewWork() async throws {
        let cloud = tempDir(), a = try phone(cloud), b = try phone(cloud)
        let gone = try a.library.create(.document, name: "Via", in: nil, content: text("x")), kept = try a.library.create(.document, name: "Resta", in: nil, content: text("x"))
        await a.sync.enable(); await b.sync.enable()
        try b.library.package(kept.id).write(content: text("lavoro nuovo"))
        try a.library.deleteForever(gone.id); try a.library.deleteForever(kept.id)
        await a.sync.now(); await b.sync.now(); await a.sync.now()
        #expect(b.library.items[gone.id] == nil && a.library.items[gone.id] == nil)
        #expect(try said(a.library, kept.id) == "lavoro nuovo")
    }

    @Test func arrivingNewerAndOpenAreLeftAlone() async throws {
        let cloud = tempDir(), a = try phone(cloud), b = try phone(cloud)
        let i = try a.library.create(.document, name: "Aperta", in: nil, content: text("1"))
        await a.sync.enable(); await b.sync.enable()
        try Data().write(to: cloud.appending(path: ".\(UUID().uuidString).tipmark.icloud"))
        var future = Item(kind: .folder, name: "Futuro"); future.format = 99
        let u = cloud.appending(path: "\(future.id.uuidString).tipmark")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        try JSONEncoder.tipmark.encode(future).write(to: u.appending(path: "meta.json"))
        try a.library.package(i.id).write(content: text("2"))
        await a.sync.now()
        #expect(a.sync.report.arriving == 1 && a.sync.report.skipped == 1 && a.library.items.count == 1)
        b.sync.busy = { $0 == i.id }
        await b.sync.now()
        #expect(try said(b.library, i.id) == "1")
        b.sync.busy = { _ in false }
        await b.sync.now()
        #expect(try said(b.library, i.id) == "2")
    }

    @Test func fontTravels() async throws {
        let cloud = tempDir(), a = try phone(cloud), b = try phone(cloud)
        try Data("uno".utf8).write(to: PersonalFont.url(a.library.root))
        await a.sync.enable(); await b.sync.enable()
        #expect(try Data(contentsOf: PersonalFont.url(b.library.root)) == Data("uno".utf8))
        try Data("due".utf8).write(to: PersonalFont.url(b.library.root))
        await b.sync.now(); await a.sync.now()
        #expect(try Data(contentsOf: PersonalFont.url(a.library.root)) == Data("due".utf8))
    }
    @Test func openingWaitsForTheArrivingVersion() async throws {
        let cloud = tempDir(), a = try phone(cloud), b = try phone(cloud)
        let i = try a.library.create(.document, name: "Aperta", in: nil, content: text("1"))
        await a.sync.enable(); await b.sync.enable()
        try a.library.package(i.id).write(content: text("2")); await a.sync.now()
        var seen: String?, opening: Task<Void, Never>?
        b.sync.busy = { id in if id == i.id { opening = Task { await b.sync.settled(id); seen = try? said(b.library, id) } }; return false }
        await b.sync.now(); await opening?.value
        #expect(seen == "2")
    }
}
