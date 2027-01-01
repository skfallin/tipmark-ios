import Testing
import SwiftData
import PDFKit
import PencilKit
@testable import Tipmark

@MainActor struct SearchTests {
    private func index() throws -> SearchIndex { try SearchIndex.open(tempDir().appending(path: "i/indice.store")) }
    private func text(_ t: String, _ c: NoteContent, at p: CGPoint = CGPoint(x: 100, y: 100)) -> CanvasObject {
        CanvasObject(layer: c.layers[0].id, frame: CGRect(origin: p, size: CGSize(width: 200, height: 40)), kind: .text(t, TextStyle()))
    }
    @Test func ignoresCaseAndAccents() async throws {
        let x = try index(), a = UUID()
        try await x.replace(item: a, rows: [IndexRow(source: .ink, text: "Ecco PERCHÉ funziona")])
        #expect(try await x.search("perche", titles: [a: "n"]).map(\.item) == [a])
        #expect(try await x.search("perche altro", titles: [a: "n"]).isEmpty)
        #expect(try await x.search("perche fisica", titles: [a: "Fisica #scuola"]).count == 2)
    }
    @Test func hidesLockedAndTrashed() async throws {
        let l = try Library(root: tempDir()), x = try index()
        let f = try l.create(.folder, name: "Segreta", in: nil)
        var ids: [UUID] = []
        for (n, p) in [("a", nil), ("b", f.id), ("c", nil)] as [(String, UUID?)] {
            var c = NoteContent(); c.objects = [text("parola", c)]
            ids.append(try l.create(.note, name: n, in: p, content: c).id)
        }
        try l.update(f.id) { $0.locked = true }; try l.trash(ids[2])
        try await x.refresh(l.indexable)
        #expect(try await x.search("parola", titles: l.searchable).map(\.item) == [ids[0]])
        #expect(try await x.search("Segreta", titles: l.searchable).isEmpty)
    }
    @Test func rebuildGivesSameResultsAndForgetsDeleted() async throws {
        let l = try Library(root: tempDir()), x = try index()
        var c = NoteContent(); c.objects = [text("uno due", c), text("due tre", c, at: CGPoint(x: 100, y: 900))]
        let i = try l.create(.note, name: "n", in: nil, content: c)
        try await x.refresh(l.indexable)
        let a = try await x.search("due", titles: l.searchable)
        try await x.clear(); try await x.refresh(l.indexable); try await x.refresh(l.indexable)
        let b = try await x.search("due", titles: l.searchable)
        #expect(a.count == 2 && Set(a.map(\.text)) == Set(b.map(\.text)) && b.count == 2)
        try l.deleteForever(i.id); try await x.refresh(l.indexable)
        #expect(try await x.search("due", titles: [i.id: ""]).isEmpty)
    }
    @Test func hitCarriesRect() async throws {
        let l = try Library(root: tempDir()), x = try index()
        var c = NoteContent(); c.objects = [text("traguardo", c, at: CGPoint(x: 4000, y: 7000))]
        try l.create(.note, name: "n", in: nil, content: c)
        try await x.refresh(l.indexable)
        #expect(try await x.search("trag", titles: l.searchable).first?.rect == CGRect(x: 4000, y: 7000, width: 200, height: 40))
    }

    // MARK: PDF e OCR
    private func pdf(_ words: String?, scan: Bool = false) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).pdfData { r in
            for _ in 0..<2 {
                r.beginPage()
                guard let words else { continue }
                let draw = { (words as NSString).draw(at: CGPoint(x: 50, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 32), .foregroundColor: UIColor.black]) }
                if scan { UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600)).image { _ in UIColor.white.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: 400, height: 600)); draw() }.draw(at: .zero) } else { draw() }
            }
        }
    }
    private func note(_ d: Data) throws -> (Library, Item) {
        let l = try Library(root: tempDir())
        return (l, try l.create(.pdf, name: "p", in: nil, content: try PDFImport.content(d), original: (d, "pdf")))
    }
    @Test func originalBytesUnchanged() async throws {
        let d = pdf("Relazione"), (l, i) = try note(d), s = try await NoteSession(library: l, id: i.id)
        s.ink(s.content.layers[0].id, PKDrawing(strokes: [hline(50, 50)])); await s.close()
        #expect(try l.package(i.id).data(i.original!) == d)
    }
    @Test func annotatedCopyHasSamePagesAndSelectableText() async throws {
        let (l, i) = try note(pdf("Relazione")), s = try await NoteSession(library: l, id: i.id)
        s.ink(s.content.layers[0].id, PKDrawing(strokes: [hline(50, 50)]))
        let out = try #require(PDFDocument(data: try await NoteRenderer.pdf(s.snapshot, rects: s.snapshot.pages)))
        #expect(out.pageCount == 2 && out.string?.contains("Relazione") == true)
        #expect(out.page(at: 0)?.bounds(for: .mediaBox).size == CGSize(width: 400, height: 600))
        var t = NoteText(s.snapshot, original: i.original); let r = await t.find("RELAZIONE")
        #expect(r.count == 2 && r[0].minX > 40 && r[0].minY > 80 && r[0].maxY < 160, "\(r)")
    }
    @Test func scanGetsOCRText() async throws {
        let (l, i) = try note(pdf("Bolletta 2026", scan: true)), s = try NoteSnapshot(package: l.package(i.id), item: i)
        #expect(PDFDocument(url: try l.package(i.id).blobURL(i.original!))?.string?.contains("Bolletta") != true)
        let rows = await NoteText(s, original: i.original).rows()
        let r = try #require(rows.first { $0.text.contains("Bolletta") })
        #expect(r.source == .ocr && r.rect!.minY > 80 && r.rect!.maxY < 160)
    }
    @Test func protectedPDFOpensWithPassword() throws {
        let d = PDFDocument(data: pdf("Chiuso"))!.dataRepresentation(options: [PDFDocumentWriteOption.userPasswordOption: "abc", .ownerPasswordOption: "xyz"])!
        #expect(throws: PDFImport.Problem.protected) { try PDFImport.content(d) }
        #expect(PDFImport.unlock(d, "no") == nil)
        let o = try #require(PDFImport.unlock(d, "abc"))
        #expect(try PDFImport.content(o).pages.count == 2 && PDFDocument(data: o)?.string?.contains("Chiuso") == true)
    }
}
