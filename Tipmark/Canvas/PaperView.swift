import UIKit

/// Carta a schermo: linee vettoriali preparate in un'area più larga di quella visibile, poi solo trasformate.
final class PaperView: UIView {
    private let board = CALayer()
    private let lines: [(PaperMark.Weight, CAShapeLayer)] = [(.light, CAShapeLayer()), (.strong, CAShapeLayer()), (.accent, CAShapeLayer())]
    private let dots = CAShapeLayer(), words = CALayer()
    private var sheets: [CALayer] = [], tiles: [Int: PDFTiles] = [:]
    private let host = UIView()
    private var paper = Paper(), pages: [Page] = [], rects: [CGRect] = [], infinite = true, dark = false
    private var pdf: CGPDFDocument?, pdfID: BlobID?

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false; clipsToBounds = true
        host.layer.anchorPoint = .zero; addSubview(host)
        board.anchorPoint = .zero
        for l in lines.map(\.1) + [dots] { l.fillColor = nil; l.anchorPoint = .zero; l.contentsScale = 2 }
        dots.lineCap = .round
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ c: NoteContent, rects r: [CGRect], session: NoteSession, dark d: Bool) {
        paper = c.paper; pages = c.pages; infinite = c.layout == .infinite; dark = d
        if r != rects || r.count != sheets.count && !infinite {
            rects = r
            sheets.forEach { $0.removeFromSuperlayer() }; tiles.values.forEach { $0.removeFromSuperview() }; tiles = [:]
            sheets = infinite ? [] : r.map { q in
                let l = CALayer(); l.frame = q; l.shadowOpacity = 0.18; l.shadowRadius = 6; l.shadowOffset = CGSize(width: 0, height: 2)
                l.shadowPath = CGPath(rect: CGRect(origin: .zero, size: q.size), transform: nil); return l
            }
        }
        let sheet = UIColor(hex: paper.color) ?? (dark ? UIColor(white: 0.13, alpha: 1) : .white)
        off { for l in sheets { l.backgroundColor = sheet.cgColor; host.layer.insertSublayer(l, at: 0) }
            for l in lines.map(\.1) + [dots, words] { host.layer.addSublayer(l) } }
        backgroundColor = infinite ? sheet : (dark ? UIColor(white: 0.05, alpha: 1) : UIColor(white: 0.9, alpha: 1))
        let id = pages.contains { $0.pdfPage != nil } ? session.item.original : nil
        if id != pdfID { pdfID = id; pdf = id.flatMap { try? session.package.blobURL($0) }.flatMap { CGPDFDocument($0 as CFURL) } }
    }
    func follow(_ t: CGAffineTransform) { host.transform = t }
    private func off(_ f: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); f(); CATransaction.commit() }

    func prepare(_ area: CGRect, zoom: CGFloat) {
        let every = PaperRenderer.every(paper, zoom: zoom), o = area.origin
        var marks: [PaperMark] = []
        for r in rects where r.intersects(area) { marks += PaperRenderer.marks(paper, page: r, visible: area, every: every) }
        let paths: [(PaperMark.Weight, CGMutablePath)] = [(.light, .init()), (.strong, .init()), (.accent, .init())], row = CGMutablePath()
        var step: CGFloat = 0, texts: [CALayer] = []
        let color = PaperRenderer.lineColor(paper, dark: dark)
        for m in marks {
            switch m {
            case .line(let a, let b, let w): let p = paths.first { $0.0 == w }!.1; p.move(to: a - o); p.addLine(to: b - o)
            case .dots(let y, let a, let b, let d): step = d; row.move(to: CGPoint(x: a, y: y) - o); row.addLine(to: CGPoint(x: b + 0.1, y: y) - o)
            case .text(let t, let p, let z):
                let l = CATextLayer(), f = UIFont.systemFont(ofSize: z, weight: .medium)
                l.string = NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: color.withAlphaComponent(0.8)])
                l.contentsScale = min(max(zoom * 3, 1), 9); l.frame = CGRect(origin: p, size: (t as NSString).size(withAttributes: [.font: f])).insetBy(dx: -1, dy: -1); texts.append(l)
            }
        }
        off {
            for (w, l) in lines { l.position = o; l.path = paths.first { $0.0 == w }!.1; l.strokeColor = color.cgColor; l.lineWidth = PaperRenderer.width(w) * CGFloat(every > 1 ? 1.4 : 1) }
            dots.position = o; dots.path = row; dots.lineWidth = 2.4 * CGFloat(max(1, every / 2)); dots.lineDashPattern = step > 0 ? [0, NSNumber(value: step)] : nil
            dots.strokeColor = color.withAlphaComponent(min(1, color.cgColor.alpha * 1.8)).cgColor
            words.sublayers = texts
        }
        guard let pdf else { return }
        for i in pages.indices where i < rects.count {
            let near = rects[i].intersects(area)
            if near, tiles[i] == nil, let n = pages[i].pdfPage, let p = pdf.page(at: n + 1) { let v = PDFTiles(page: p); v.frame = rects[i]; host.insertSubview(v, at: 0); host.layer.insertSublayer(v.layer, above: sheets.last); tiles[i] = v }
            else if !near { tiles.removeValue(forKey: i)?.removeFromSuperview() }
        }
    }
}

/// Pagina PDF a tasselli: resta nitida a ogni zoom senza un'immagine enorme.
final class PDFTiles: UIView {
    final class Tiled: CATiledLayer { override class func fadeDuration() -> CFTimeInterval { 0.08 } }
    override class var layerClass: AnyClass { Tiled.self }
    private let page: CGPDFPage
    private static let lock = NSLock()
    init(page: CGPDFPage) {
        self.page = page; super.init(frame: .zero)
        isOpaque = false; backgroundColor = .clear; contentScaleFactor = 1
        let t = layer as! CATiledLayer; t.levelsOfDetail = 5; t.levelsOfDetailBias = 4; t.tileSize = CGSize(width: 768, height: 768)
    }
    required init?(coder: NSCoder) { fatalError() }
    // Chiamato da più thread: la pagina PDF si legge uno alla volta.
    override func draw(_ layer: CALayer, in ctx: CGContext) { Self.lock.withLock { NoteRenderer.draw(page, in: CGRect(origin: .zero, size: layer.bounds.size), ctx) } }
    override func draw(_ rect: CGRect) {}
}
