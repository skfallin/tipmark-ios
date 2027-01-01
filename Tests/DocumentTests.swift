import Testing
import Foundation
@testable import Tipmark

@MainActor struct DocumentTests {
    static let all: [Block] = [
        Block(kind: .heading(1), text: "Uno"), Block(kind: .heading(3), text: "Tre **forte**"),
        Block(text: "Riga *una*\nriga due"), Block(text: "# non è un titolo"), Block(text: "\\ barra"), Block(text: "1. non è un elenco"),
        Block(kind: .bullet, text: "a"), Block(kind: .bullet, text: "b", indent: 1), Block(kind: .numbered, text: "c", indent: 2), Block(kind: .bullet, text: "d"),
        Block(kind: .numbered, text: "uno"), Block(kind: .numbered, text: "due"),
        Block(kind: .task(done: false), text: "da fare"), Block(kind: .task(done: true), text: "fatto", indent: 1),
        Block(kind: .quote, text: "cita\nancora"), Block(kind: .quote, text: "altra"),
        Block(kind: .code, text: "let a = 1\n\n```\n# b"), Block(kind: .equation, text: "\\frac{a}{b}"), Block(kind: .rule),
        Block(kind: .table([["a|b", "c\\d"], ["x\ny", ""]])), Block(kind: .image("abc.png"), text: "Una foto"),
    ]
    func same(_ a: [Block], _ b: [Block]) -> Bool { a.map { Block(id: b[0].id, kind: $0.kind, text: $0.text, indent: $0.indent) } == b.map { Block(id: b[0].id, kind: $0.kind, text: $0.text, indent: $0.indent) } }

    @Test func oddLinksAreNotLinks() {
        for t in [".", "..", "a.", "...a", "1.5"] { #expect(Links.url(t) == nil) }
        #expect(Links.url("esempio.it")?.absoluteString == "https://esempio.it")
    }
    @Test func markdownRoundTrip() {
        for b in Self.all where b.indent == 0 { #expect(same(Markdown.parse(Markdown.write([b])), [b]), "\(b.kind) \(Markdown.write([b]))") }
        let back = Markdown.parse(Markdown.write(Self.all))
        #expect(same(back, Self.all), "\(Markdown.write(Self.all))")
        #expect(Block.numbers(Self.all).compactMap(\.self) == [1, 1, 2])
    }
    @Test func unknownSyntaxStaysText() {
        for t in ["<div>ciao</div>", "[^1]: una nota", "| solo una riga |", "- ", "$$ aperta", "![x](https://a.it/b.png)", "#senza spazio"] {
            let b = Markdown.parse(t, image: { _ in nil })
            #expect(b.map(\.text).joined() == t.trimmingCharacters(in: .whitespaces) || b.map(\.kind) == [.bullet], "\(t) → \(b)")
        }
        #expect(Markdown.parse("```\naperto\nancora").first?.text == "aperto\nancora")
        #expect(Markdown.parse("a\r\n\r\nb").map(\.text) == ["a", "b"])
    }
    @Test func inlineStyles() {
        let r = Inline.runs("a **b *c*** `*d*` [e](https://f.it) 2 * 3 * 4 \\*g\\* snake_case_x")
        #expect(r.map(\.text).joined() == "a b c *d* e 2 * 3 * 4 *g* snake_case_x", "\(r.map(\.text))")
        #expect(r.first { $0.text == "b " }?.style == .bold); #expect(r.first { $0.text == "c" }?.style == [.bold, .italic])
        #expect(r.first { $0.text == "*d*" }?.style == .code); #expect(r.first { $0.text == "e" }?.link == "https://f.it")
    }
    @Test func docxOpens() throws {
        let png = solid(.red, 40, 20)
        let d = try Docx.write(Self.all + [Block(text: "Tag <b> & \"virgolette\" [sito](https://a.it/?a=1&b=2)")], image: { _ in png })
        let u = FileManager.default.temporaryDirectory.appending(path: "prova.docx"); try d.write(to: u)
        try d.write(to: URL(filePath: "/tmp/tipmark-prova.docx"))
        #expect(d.prefix(2) == Data("PK".utf8)); #expect(d.count > 2000)
    }
    @Test func editorSplitsAndMerges() async throws {
        let s = try await session(), e = DocEditor(session: s)
        e.setText("Uno due", in: e.blocks[0].id)
        e.split(e.blocks[0].id, at: NSRange(location: 3, length: 1))
        #expect(e.blocks.map(\.text) == ["Uno", "due"])
        e.setText("- ", in: e.blocks[1].id, typed: true)
        #expect(e.blocks[1].kind == .bullet && e.blocks[1].text == "")
        e.split(e.blocks[1].id, at: NSRange(location: 0, length: 0))
        #expect(e.blocks[1].kind == .paragraph && e.blocks.count == 2)
        e.setText("due", in: e.blocks[1].id); e.mergeBack(e.blocks[1].id)
        #expect(e.blocks.map(\.text) == ["Unodue"]); #expect(e.focus?.caret == 3)
        while s.canUndo { s.undoLast() }
        #expect(e.blocks.map(\.text) == [""])
    }
    /// Aprire un pannello chiude la tastiera: si inserisce comunque dove si stava scrivendo.
    @Test func insertsWhereYouWere() async throws {
        let s = try await session(), e = DocEditor(session: s)
        e.setText("uno", in: e.blocks[0].id); e.split(e.blocks[0].id, at: NSRange(location: 3, length: 0)); e.setText("due", in: e.blocks[1].id)
        e.editing = e.blocks[0].id; e.selection = NSRange(location: 3, length: 0); e.editing = nil
        e.save(.table([["a"]]), in: nil)
        #expect(e.blocks.map(\.kind) == [.paragraph, .table([["a"]]), .paragraph])
        e.addLink(URL(string: "https://esempio.it/a(b)")!)
        #expect(e.blocks[0].text == "uno[esempio.it](https://esempio.it/a%28b%29)")
        e.insert(Block(kind: .rule)); e.delete(e.blocks[3].id); e.delete(e.blocks[0].id)
        e.addLink(URL(string: "https://esempio.it")!)
        #expect(e.blocks.last?.kind == .paragraph && e.blocks.last?.text == "[esempio.it](https://esempio.it)")
        e.setKind(.bullet, of: e.blocks.last!.id); e.split(e.blocks.last!.id, at: NSRange(location: 0, length: 0)); e.indent(e.blocks.last!.id, 1)
        #expect(e.blocks.last?.indent == 1)
    }
}
