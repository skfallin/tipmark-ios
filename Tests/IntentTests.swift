import Foundation
import Testing
@testable import Tipmark

@MainActor @Suite struct IntentTests {
    private func model() throws -> AppModel {
        let d = try tempDir()
        return try AppModel(root: d.appending(path: "Libreria"), index: SearchIndex.open(d.appending(path: "Ricerca/indice.store")))
    }

    @Test func feedExcludesLocked() throws {
        let l = try model().library
        let folder = try l.create(.folder, name: "Segreta", in: nil)
        let inside = try l.create(.note, name: "Dentro", in: folder.id, content: NoteContent())
        let own = try l.create(.note, name: "Chiusa", in: nil, content: NoteContent())
        let gone = try l.create(.note, name: "Buttata", in: nil, content: NoteContent())
        let free = try l.create(.document, name: "Libera", in: nil, content: NoteContent(blocks: [Block()]))
        for i in [inside, own, gone, free] { try l.update(i.id) { $0.favorite = true } }
        try l.update(folder.id) { $0.locked = true }; try l.update(own.id) { $0.locked = true }; try l.update(gone.id) { $0.trashed = .now }
        let f = Feed(l, sealed: false)
        #expect(f.recent.map(\.name) == ["Libera"] && f.favorite.map(\.name) == ["Libera"])
        let text = String(data: try JSONEncoder().encode(f), encoding: .utf8)!
        for n in ["Segreta", "Dentro", "Chiusa", "Buttata"] { #expect(!text.contains(n)) }
        #expect(Feed(l, sealed: true) == Feed())
    }

    @Test func deepLinkOpensNote() throws {
        let app = try model(), l = app.library
        let i = try l.create(.note, name: "A", in: nil, content: NoteContent())
        app.place = .trash; app.sheet = .settings
        app.follow(try #require(DeepLink(DeepLink.open(i.id).url)))
        #expect(app.path == [i.id] && app.place == .all && app.sheet == nil)
        app.follow(try #require(DeepLink(DeepLink.new.url)))
        #expect(app.path.count == 1 && app.path != [i.id] && l.items[app.path[0]]?.kind == .note)
    }

    @Test func unknownLinkIsIgnored() throws {
        let app = try model(), l = app.library
        let gone = try l.create(.note, name: "B", in: nil, content: NoteContent())
        try l.update(gone.id) { $0.trashed = .now }
        for u in ["tipmark://nota/non-un-id", "tipmark://altro", "https://nota/\(gone.id)", "tipmark://nota/\(gone.id)/x", "tipmark:"] { #expect(DeepLink(URL(string: u)!) == nil) }
        app.sheet = .settings
        app.follow(.open(UUID())); app.follow(.open(gone.id))
        #expect(app.path.isEmpty && app.sheet == .settings)
    }

    @Test func createdDocumentKeepsText() throws {
        let app = try model()
        let i = try app.addDocument(name: " ", text: "# Titolo\nCiao")
        #expect(!i.name.trimmingCharacters(in: .whitespaces).isEmpty)
        #expect(try app.library.package(i.id).content().blocks.map(\.text) == ["Titolo", "Ciao"])
    }
}
