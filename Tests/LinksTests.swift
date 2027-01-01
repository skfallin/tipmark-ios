import Foundation
import Testing
@testable import Tipmark

/// Una finta Notion che ricorda le pagine e i blocchi.
final class FakeNotion: @unchecked Sendable {
    var children: [String] = [], extended: Set<String> = [], trashed = false, missing = false, n = 0, failAppend = false
    var log: [String] = []
    private func ok(_ j: [String: Any]) -> (Int, String) { (200, String(data: try! JSONSerialization.data(withJSONObject: j), encoding: .utf8)!) }
    func reply(_ r: URLRequest, _ d: Data) -> (Int, String) {
        let p = r.url!.path().replacingOccurrences(of: "/v1/", with: ""), m = r.httpMethod!, b = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
        log.append("\(m) \(p)")
        if p == "file_uploads" { n += 1; return ok(["id": "file\(n)"]) }
        if p.hasSuffix("/send") { return ok(["status": "uploaded"]) }
        if m == "POST", p == "pages" { return ok(["id": "pagina", "url": "https://www.notion.so/pagina"]) }
        if m == "GET", p == "pages/pagina" { return missing ? (404, "{}") : ok(["id": "pagina", "in_trash": trashed]) }
        if m == "GET", p == "blocks/pagina/children" { return ok(["results": children.map { ["id": $0, "type": "paragraph", "has_children": extended.contains($0)] as [String: Any] }, "has_more": false]) }
        if m == "PATCH", p == "blocks/pagina/children" {
            if failAppend { return (400, "{}") }
            let new = (b["children"] as? [[String: Any]] ?? []).map { _ in n += 1; return "b\(n)" }
            let after = ((b["position"] as? [String: Any])?["after_block"] as? [String: Any])?["id"] as? String
            children.insert(contentsOf: new, at: after.flatMap(children.firstIndex).map { $0 + 1 } ?? children.count)
            return ok(["results": new.map { ["id": $0] }])
        }
        if m == "DELETE" { children.removeAll { p == "blocks/" + $0 }; return ok(["id": p]) }
        return (500, "{}")
    }
    @MainActor func client() -> Notion { Notion(token: "ntn_segreto", net: FakeNet.session { self.reply($0, $1) }) }
}

/// Stanno con le prove dell'AI perché usano la stessa rete finta, una alla volta.
extension AITests {
    func draft(_ blocks: [Block]) -> LinkDraft { LinkDraft(id: UUID(), name: "Lezione", blocks: blocks) { _ in solid(.red, 4, 4) } }

    @Test func firstSendCreatesThenUpdates() async throws {
        let f = FakeNotion(), c = f.client(), d = draft([Block(kind: .image("p")), Block(text: "Ciao")]); var link: NotionLink?
        try await c.send(d, to: nil, under: "madre") { link = $0 }
        let made = try #require(FakeNet.seen.first { $0.request.url?.path() == "/v1/pages" })
        #expect((made.body["parent"] as? [String: Any])?["page_id"] as? String == "madre" && made.request.value(forHTTPHeaderField: "Notion-Version") == "2026-12-01")
        #expect(link?.page == "pagina" && link?.blocks == f.children && f.children.count == 2)
        let old = f.children; f.log = []
        try await c.send(d, to: link, under: "madre") { link = $0 }
        #expect(!f.log.contains("POST pages") && f.children.count == 2 && Set(f.children).isDisjoint(with: old) && link?.blocks == f.children)
    }
    @Test func updateTouchesOnlyOwnBlocks() async throws {
        let f = FakeNotion(), c = f.client(); f.children = ["mio1", "tuo1", "mio2", "tuo2", "mio3"]; f.extended = ["mio3"]; f.n = 10
        var link = NotionLink(page: "pagina", blocks: ["mio1", "mio2", "mio3", "sparito"])
        try await c.send(draft([Block(text: "Nuovo")]), to: link, under: "madre") { link = $0 }
        // Restano i blocchi altrui, e il nostro in cui qualcuno ha scritto dentro.
        #expect(f.children == ["tuo1", "tuo2", "mio3", "b11"] && link.blocks == ["b11"])
        #expect(f.log.filter { $0.hasPrefix("DELETE") } == ["DELETE blocks/mio1", "DELETE blocks/mio2"])
        // Se l'aggiunta non riesce, non si cancella nulla.
        f.failAppend = true
        await #expect(throws: LinkError.rejected) { try await c.send(draft([Block(text: "Altro")]), to: link, under: "madre") { link = $0 } }
        #expect(f.children.contains("b11") && link.blocks == ["b11"])
    }
    @Test func deletedPageAsksToRecreate() async throws {
        let f = FakeNotion(), c = f.client(), link = NotionLink(page: "pagina", blocks: [])
        for gone in [true, false] {
            f.missing = gone; f.trashed = !gone; f.log = []
            await #expect(throws: LinkError.gone) { try await c.send(draft([Block(text: "x")]), to: link, under: "madre") { _ in } }
            #expect(f.log == ["GET pages/pagina"])
        }
    }
    @Test func longTextIsSplitAt2000() throws {
        let t = String(repeating: "è🙂 ", count: 1500) + "**fine**"
        let b = Notion.blocks(Block(text: t)), rich = b.flatMap { ($0["paragraph"] as? [String: Any])?["rich_text"] as? [[String: Any]] ?? [] }
        let parts = rich.compactMap { ($0["text"] as? [String: Any])?["content"] as? String }
        #expect(parts.allSatisfy { $0.utf16.count <= 2000 } && parts.joined() == Inline.plain(t))
        #expect((rich.last?["annotations"] as? [String: Any])?["bold"] as? Bool == true)
        let odd = "2*3*4 [x](y) _a_ `b` <i> &amp; ~~no~~ \\ ![z](k)"
        #expect(Inline.plain(Inline.escape(odd)) == odd)
        let table = Notion.blocks(Block(kind: .table(Array(repeating: ["a", "b"], count: 250))))
        #expect(table.count == 3)
        let batches = Notion.batches(Array(repeating: Notion.blocks(Block(text: "x"))[0], count: 250) + table)
        #expect(batches.allSatisfy { $0.count <= 100 } && batches.map(\.count).reduce(0, +) == 253)
    }
    @Test func todoistTask() async throws {
        let s = FakeNet.session { _, _ in (200, #"{"id":"6X7r"}"#) }
        let u = try await Todoist(token: "tok", net: s).add("  Comprare il pane\ne il latte\n")
        let (r, b) = try #require(FakeNet.seen.first)
        #expect(u.absoluteString == "https://app.todoist.com/app/task/6X7r" && r.url?.absoluteString == "https://api.todoist.com/api/v1/tasks" && r.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        #expect(b["content"] as? String == "Comprare il pane" && b["description"] as? String == "e il latte")
        let long = Todoist.split(String(repeating: "a", count: 700)); #expect(long.0.count == 500 && long.1.count == 200)
        await #expect(throws: LinkError.badKey) { try await Todoist(token: "x", net: FakeNet.session { _, _ in (401, "") }).add("a") }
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
