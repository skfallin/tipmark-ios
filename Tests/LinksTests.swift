import Foundation
import Testing
@testable import Tipmark

@MainActor struct LinksTests {
    func draft(_ blocks: [Block]) -> LinkDraft { LinkDraft(id: UUID(), name: "Lezione", blocks: blocks) { _ in solid(.red, 4, 4) } }

    @Test func escapedTextReadsBackTheSame() {
        let odd = "2*3*4 [x](y) _a_ `b` <i> &amp; ~~no~~ \\ ![z](k)"
        #expect(Inline.plain(Inline.escape(odd)) == odd)
    }
    @Test func obsidianNeverOverwritesForeignFile() async throws {
        let dir = try tempDir(), mine = dir.appending(path: "Lezione.md"), second = dir.appending(path: "Lezione 2.md"), fm = FileManager.default
        try "del mio archivio".write(to: mine, atomically: true, encoding: .utf8)
        var d = draft([Block(kind: .image("p")), Block(text: "Uno")])
        #expect(try await Obsidian.write(d, in: dir, last: nil) == "Lezione 2.md")
        #expect(try String(contentsOf: mine, encoding: .utf8) == "del mio archivio")
        let first = try String(contentsOf: second, encoding: .utf8)
        #expect(first.contains("Uno") && first.contains("](Allegati%20Tipmark/"))
        #expect(try fm.contentsOfDirectory(atPath: dir.appending(path: "Allegati Tipmark").path).count == 1)
        // Il proprio file si aggiorna, anche se la nota ha cambiato nome…
        d.blocks[1].text = "Due"; d.name = "Altro nome"
        #expect(try await Obsidian.write(d, in: dir, last: "Lezione 2.md") == "Lezione 2.md")
        // …ma se è stato modificato in Obsidian non è più solo nostro.
        let edited = try String(contentsOf: second, encoding: .utf8) + "\nuna mia aggiunta"; try edited.write(to: second, atomically: true, encoding: .utf8)
        #expect(try await Obsidian.write(d, in: dir, last: "Lezione 2.md") == "Altro nome.md")
        #expect(try String(contentsOf: second, encoding: .utf8) == edited)
    }
    @Test func aVeryLongTitleStillFindsAFreeName() async throws {
        let dir = try tempDir(), long = String(repeating: "a", count: 200)
        var d = draft([Block(text: "Uno")]); d.name = long
        let first = FileName.safe(long, ext: "md")
        try "altrui".write(to: dir.appending(path: first), atomically: true, encoding: .utf8)
        #expect(try await Obsidian.write(d, in: dir, last: nil) != first)
    }
}
