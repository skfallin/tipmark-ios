import PDFKit
import PencilKit

extension CanvasObject {
    var texts: [String] {
        switch kind {
        case .text(let t, _), .latex(let t, _): [t]
        case .table(let r): r.flatMap { $0 }
        case .link(let l): [l.title, l.detail, l.url.absoluteString]
        case .audio(let a): [a.transcript]
        default: []
        }
    }
}
extension String {
    /// Senza badare a maiuscole e accenti.
    func matches(_ q: String) -> Bool { range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    var words: [String] { split(whereSeparator: \.isWhitespace).map(String.init) }
}

/// Tutto il testo che una nota contiene, scritto in qualunque modo, e dove si trova.
struct NoteText {
    let snapshot: NoteSnapshot
    private let doc: PDFDocument?
    private let original: BlobID?
    private var ink: [PKStrokeRecognizer] = []

    init(_ s: NoteSnapshot, original: BlobID?) {
        snapshot = s; self.original = original
        doc = s.state.content.pages.contains { $0.pdfPage != nil } ? original.flatMap { try? s.assets.package.blobURL($0) }.flatMap(PDFDocument.init(url:)) : nil
    }
    private var content: NoteContent { snapshot.state.content }
    private var layers: [NoteLayer] { content.layers.filter { !$0.hidden } }
    private var objects: [CanvasObject] { let l = Set(layers.map(\.id)); return content.objects.filter { l.contains($0.layer) } }
    private var pdfPages: [(rect: CGRect, page: PDFPage, index: Int)] {
        guard let doc else { return [] }
        return zip(content.pages, snapshot.pages).compactMap { p, r in p.pdfPage.flatMap { i in doc.page(at: i).map { (r, $0, i) } } }
    }

    // MARK: per l'indice
    func rows() async -> [IndexRow] {
        var out = content.pins.filter { !$0.name.isEmpty }.map { IndexRow(source: .text, text: $0.name, rect: CGRect(center: $0.point, size: CGSize(width: 40, height: 40))) }
        for o in objects {
            let t = o.texts.filter { !$0.isEmpty }.joined(separator: " ")
            var audio = false; if case .audio = o.kind { audio = true }
            if !t.isEmpty { out.append(IndexRow(source: audio ? .audio : .text, text: t, rect: o.bounds)) }
        }
        let b = content.blocks.map(\.plain).filter { !$0.isEmpty }.joined(separator: "\n")
        if !b.isEmpty { out.append(IndexRow(source: .text, text: b)) }
        for c in content.cards { out.append(IndexRow(source: .text, text: c.front + " " + c.back)) }
        for (r, p, _) in pdfPages { if let t = p.string, !t.isEmpty { out.append(IndexRow(source: .pdf, text: t, rect: r)) } }
        for (t, r) in await scanned() { out.append(IndexRow(source: .ocr, text: t, rect: r)) }
        for l in layers {
            let d = snapshot.state[l.id], t = await Handwriting.text(d)
            if !t.isEmpty { out.append(IndexRow(source: .ink, text: t, rect: nil)) }
        }
        return out
    }
    /// Righe lette in foto e pagine senza testo.
    private func scanned() async -> [(String, CGRect)] {
        var out: [(String, CGRect)] = []
        for o in objects {
            guard case .image(let b) = o.kind, o.rotation == 0 else { continue }
            for l in await OCR.lines(b, image: { snapshot.assets.image(b)?.cgImage }) { out.append((l.text, o.frame.part(l.box))) }
        }
        guard let original else { return out }
        for (r, p, i) in pdfPages where (p.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count < 12 {
            guard !Task.isCancelled else { break }
            let lines = await OCR.lines("\(original)-\(i)", image: { Self.picture(p, size: r.size) })
            for l in lines where !(p.string ?? "").matches(l.text) { out.append((l.text, r.part(l.box))) }
        }
        return out
    }
    private static func picture(_ p: PDFPage, size: CGSize) -> CGImage? {
        guard let page = p.pageRef else { return nil }
        let k = min(3, 4096 / max(size.width, size.height)), r = CGRect(origin: .zero, size: size)
        guard let c = CGContext(data: nil, width: Int(size.width * k), height: Int(size.height * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(c.height)); c.scaleBy(x: k, y: -k)
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(r)
        NoteRenderer.draw(page, in: r, c)
        return c.makeImage()
    }

    // MARK: dentro la nota
    /// Rettangoli da evidenziare, dall'alto in basso. Prima la frase intera, poi le singole parole.
    mutating func find(_ q: String) async -> [CGRect] {
        let q = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        if ink.isEmpty { for l in layers where !snapshot.state[l.id].strokes.isEmpty { ink.append(await Handwriting.reader(snapshot.state[l.id])) } }
        var out = await places(q)
        if out.isEmpty, q.words.count > 1 { for w in q.words { out += await places(w) } }
        return out.sorted { abs($0.minY - $1.minY) > 12 ? $0.minY < $1.minY : $0.minX < $1.minX }
    }
    private func places(_ q: String) async -> [CGRect] {
        var out = content.pins.filter { $0.name.matches(q) }.map { CGRect(center: $0.point, size: CGSize(width: 40, height: 40)) }
        out += objects.filter { $0.texts.contains { $0.matches(q) } }.map(\.bounds)
        out += await scanned().filter { $0.0.matches(q) }.map(\.1)
        for r in ink { out += await r.search(q).map(\.bounds) }
        if let doc {
            let on = pdfPages
            for s in doc.findString(q, withOptions: [.caseInsensitive, .diacriticInsensitive]) {
                for p in s.pages { for (r, page, _) in on where page === p {
                    let box = p.bounds(for: .cropBox), size = p.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
                    let b = s.bounds(for: p).applying(p.transform(for: .cropBox)), k = r.width / size.width
                    out.append(CGRect(x: r.minX + b.minX * k, y: r.minY + (size.height - b.maxY) * k, width: b.width * k, height: b.height * k))
                } }
            }
        }
        return out
    }
}
