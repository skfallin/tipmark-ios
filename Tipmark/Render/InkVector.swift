import PencilKit

/// Tratti come linee vere nel PDF. PencilKit in un contesto PDF scrive solo immagini, e a volte niente.
enum InkVector {
    private static let smooth: Set<PKInk.InkType> = [.pen, .monoline, .fountainPen]
    /// La grana di matita, pastello, acquerello, evidenziatore e cannuccia e i tratti gommati a metà restano immagini.
    static func canDraw(_ s: PKStroke) -> Bool { smooth.contains(s.ink.inkType) && s.mask == nil }

    @MainActor static func draw(_ d: PKDrawing, rect: CGRect, in ctx: CGContext) {
        var pending: [PKStroke] = []
        func flush() {
            guard !pending.isEmpty else { return }
            let p = PKDrawing(strokes: pending), r = p.bounds.insetBy(dx: -2, dy: -2).intersection(rect); pending = []
            guard !r.isNull, r.width > 0, r.height > 0 else { return }
            var im: UIImage?
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent { im = p.image(from: r, scale: min(4, NoteRenderer.maxSide / max(r.width, r.height))) }
            UIGraphicsPushContext(ctx); im?.draw(in: r); UIGraphicsPopContext()
        }
        for s in d.strokes where s.renderBounds.intersects(rect) {
            if canDraw(s) { flush(); draw(s, in: ctx) } else { pending.append(s) }
        }
        flush()
    }

    private static func draw(_ s: PKStroke, in ctx: CGContext) {
        let k = sqrt(abs(s.transform.a * s.transform.d - s.transform.b * s.transform.c))
        let pts = Array(s.path.interpolatedPoints(by: .distance(max(0.5, 1.5 / max(k, 0.01))))); guard let first = pts.first else { return }
        ctx.saveGState(); defer { ctx.restoreGState() }
        // Solo con colori trasparenti: evita che le sovrapposizioni dello stesso tratto si scuriscano.
        let alpha = s.ink.color.cgColor.alpha
        if alpha < 1 { ctx.setAlpha(alpha); ctx.beginTransparencyLayer(in: s.renderBounds.insetBy(dx: -4, dy: -4), auxiliaryInfo: nil) }
        defer { if alpha < 1 { ctx.endTransparencyLayer() } }
        ctx.concatenate(s.transform)
        ctx.setStrokeColor(s.ink.color.withAlphaComponent(1).cgColor); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        // Misurato su PencilKit (vectorMatchesPencilKit): disegna largo 2·misura−4; la stilografica ha un pennino piatto lungo l'azimut.
        let nib = s.ink.inkType == .fountainPen
        func width(_ p: PKStrokePoint, _ dir: CGFloat) -> CGFloat {
            let w = 2 * p.size.width - 4, t = dir - p.azimuth
            return ((nib ? w * hypot(sin(t), 0.258 * cos(t)) : w) * 4).rounded() / 4
        }
        if pts.count == 1 { ctx.setLineWidth(max(0.25, width(first, 0))); ctx.strokeLineSegments(between: [first.location, first.location]); return }
        // Un solo percorso finché la larghezza non cambia: file piccoli e curve pulite.
        var w: CGFloat = -1
        for (a, b) in zip(pts, pts.dropFirst()) {
            let n = max(0.25, width(b, atan2(b.location.y - a.location.y, b.location.x - a.location.x)))
            if n != w { if w > 0 { ctx.strokePath() }; w = n; ctx.setLineWidth(n); ctx.move(to: a.location) }
            ctx.addLine(to: b.location)
        }
        ctx.strokePath()
    }
}
