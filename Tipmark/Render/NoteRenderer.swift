import UIKit
import PencilKit

enum ExportFormat: String, CaseIterable, Identifiable { case png = "PNG", jpeg = "JPEG", pdf = "PDF"; var id: String { rawValue }; var ext: String { self == .jpeg ? "jpg" : rawValue.lowercased() } }

/// Copia ferma di una nota: esportare non dipende da ciò che succede sulla tela.
struct NoteSnapshot: @unchecked Sendable {
    var state: NoteState
    var assets: Assets
    var pdf: CGPDFDocument?
    var pages: [CGRect] { PageLayout.rects(state) }
    /// Area da esportare per "tutta la nota".
    var wholeRect: CGRect {
        guard state.content.layout == .infinite else { return pages.reduce(CGRect.null) { $0.union($1) } }
        return (state.contentBounds ?? CGRect(center: CGPoint(x: NoteContent.side / 2, y: NoteContent.side / 2), size: CGSize(width: 794, height: 1123))).insetBy(dx: -24, dy: -24)
    }
}

enum NoteRenderer {
    /// Lato massimo: oltre, la memoria non basta e la scala si riduce da sola.
    static let maxSide: CGFloat = 8192

    static func image(_ s: NoteSnapshot, rect: CGRect, scale: CGFloat, paper: Bool = true, transparent: Bool = false, tapes: Bool = true, outside: UIColor = .white) async -> UIImage? {
        guard rect.width > 0, rect.height > 0 else { return nil }
        let k = min(scale, maxSide / max(rect.width, rect.height))
        let w = max(1, Int((rect.width * k).rounded())), h = max(1, Int((rect.height * k).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: k, y: -k)
        await draw(s, rect: rect, in: ctx, paper: paper, transparent: transparent, tapes: tapes, pixels: k, outside: outside)
        return ctx.makeImage().map { UIImage(cgImage: $0, scale: 1, orientation: .up) }
    }

    /// Una pagina PDF per rettangolo, con tratti vettoriali.
    static func pdf(_ s: NoteSnapshot, rects: [CGRect], paper: Bool = true, tapes: Bool = true) async throws -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: rects.first?.size ?? CGSize(width: 794, height: 1123))
        guard let c = CGDataConsumer(data: data as CFMutableData), let ctx = CGContext(consumer: c, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
        for r in rects {
            var b = CGRect(origin: .zero, size: r.size)
            ctx.beginPage(mediaBox: &b)
            ctx.translateBy(x: 0, y: r.height); ctx.scaleBy(x: 1, y: -1)
            await draw(s, rect: r, in: ctx, paper: paper, transparent: false, tapes: tapes, pixels: nil)
            ctx.endPage()
        }
        ctx.closePDF()
        return data as Data
    }

    /// `pixels` nil = destinazione vettoriale. Il contesto ha l'origine in alto a sinistra di `rect`.
    private static func draw(_ s: NoteSnapshot, rect: CGRect, in ctx: CGContext, paper: Bool, transparent: Bool, tapes: Bool, pixels: CGFloat?, outside: UIColor = .white) async {
        let c = s.state.content
        ctx.saveGState(); ctx.translateBy(x: -rect.minX, y: -rect.minY); ctx.clip(to: rect)
        if !transparent {
            ctx.setFillColor((c.layout == .infinite ? (UIColor(hex: paper ? c.paper.color : nil) ?? .white) : outside).cgColor); ctx.fill(rect)
        }
        for (i, p) in s.pages.enumerated() where p.intersects(rect) {
            if !transparent, let col = paper ? UIColor(hex: c.paper.color) ?? (c.layout == .infinite ? nil : .white) : c.layout == .infinite ? nil : .white { ctx.setFillColor(col.cgColor); ctx.fill(p) }
            if c.pages.indices.contains(i), let n = c.pages[i].pdfPage, let page = s.pdf?.page(at: n + 1) { draw(page, in: p, ctx) }
            else if paper { PaperRenderer.draw(c.paper, page: p, visible: rect, in: ctx) }
        }
        for l in c.layers where !l.hidden {
            let objs = c.objects.filter { $0.layer == l.id && !$0.isTape }
            MapLayout.drawEdges(c.objects, layer: l.id, in: ctx)
            for o in MapLayout.visible(objs, all: c.objects) where o.bounds.intersects(rect) { place(o, s.assets, ctx, pixels) }
            let d = MapLayout.visibleInk(s.state[l.id], c.objects)
            guard !d.bounds.isNull, d.bounds.intersects(rect) else { continue }
            if let k = pixels {
                var im: UIImage?
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent { im = d.image(from: rect, scale: k) }
                if let im { UIGraphicsPushContext(ctx); im.draw(in: rect); UIGraphicsPopContext() }
            } else {
                await InkVector.draw(d, rect: rect, in: ctx)
            }
        }
        if tapes { for o in c.objects where o.isTape && o.bounds.intersects(rect) && c.layers.contains(where: { $0.id == o.layer && !$0.hidden }) { place(o, s.assets, ctx, pixels) } }
        ctx.restoreGState()
    }
    private static func place(_ o: CanvasObject, _ a: Assets, _ ctx: CGContext, _ px: CGFloat?) {
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.concatenate(o.transform); ctx.translateBy(x: o.frame.minX, y: o.frame.minY)
        ObjectRenderer.draw(o, assets: a, in: ctx, scale: px ?? 3)
    }
    static func draw(_ page: CGPDFPage, in r: CGRect, _ ctx: CGContext) {
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.clip(to: r); ctx.translateBy(x: r.minX, y: r.maxY); ctx.scaleBy(x: 1, y: -1)
        let box = page.getBoxRect(.cropBox), turned = page.rotationAngle % 180 != 0
        let size = turned ? CGSize(width: box.height, height: box.width) : box.size
        ctx.scaleBy(x: r.width / size.width, y: r.height / size.height)
        ctx.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        ctx.drawPDFPage(page)
    }
}
