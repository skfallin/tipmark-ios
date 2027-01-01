import UIKit
import SwiftMath

/// Unico disegno degli oggetti, a schermo e in esportazione. Coordinate locali: (0,0) in alto a sinistra.
enum ObjectRenderer {
    static let padding: CGFloat = 8

    static func draw(_ o: CanvasObject, assets: Assets, in ctx: CGContext, dark: Bool = false, scale: CGFloat = 2) {
        let r = CGRect(origin: .zero, size: o.frame.size)
        UIGraphicsPushContext(ctx); defer { UIGraphicsPopContext() }
        let ink: UIColor = dark ? .white : .black
        switch o.kind {
        case .image(let b):
            if let im = assets.image(b, maxPixel: Assets.step(max(r.width, r.height) * scale)) { im.draw(in: r) } else { missing(r, ctx, "photo") }
        case .text(let t, let s):
            if let bg = UIColor(hex: s.background) { ctx.setFillColor(bg.cgColor); UIBezierPath(roundedRect: r, cornerRadius: 10).fill() }
            text(t, s, ink: s.background != nil && s.color == nil ? .black : ink).draw(with: r.insetBy(dx: padding, dy: padding), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        case .table(let rows): table(rows, r, ctx, ink)
        case .link(let l): link(l, r, ctx, assets, dark)
        case .video(_, let poster):
            if let p = poster, let im = assets.image(p, maxPixel: Assets.step(max(r.width, r.height) * scale)) { im.draw(in: r) } else { missing(r, ctx, "video") }
            let d = min(r.width, r.height, 160) * 0.35, c = CGRect(center: r.mid, size: CGSize(width: d, height: d))
            ctx.setFillColor(UIColor(white: 0, alpha: 0.55).cgColor); ctx.fillEllipse(in: c)
            symbol("play.fill", .white, c.insetBy(dx: d * 0.3, dy: d * 0.3))
        case .latex(let t, let size):
            if let im = latex(t, size: size, color: ink) { im.draw(in: fit(im.size, in: r)) }
            else { text(t, TextStyle(size: 16), ink: .systemRed).draw(in: r) }
        case .audio(let a): audio(a, r, ctx, dark)
        case .tape(let color, let revealed):
            let c = UIColor(hex: color) ?? .systemYellow
            let p = UIBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), cornerRadius: 4)
            if revealed { c.setStroke(); p.lineWidth = 1.5; p.setLineDash([5, 4], count: 2, phase: 0); p.stroke() } else { c.setFill(); p.fill() }
        case .strokes: break
        }
    }

    static func text(_ t: String, _ s: TextStyle, ink: UIColor) -> NSAttributedString {
        var tr: UIFontDescriptor.SymbolicTraits = []
        if s.bold { tr.insert(.traitBold) }; if s.italic { tr.insert(.traitItalic) }
        let base = UIFont.systemFont(ofSize: s.size), f = base.fontDescriptor.withSymbolicTraits(tr).map { UIFont(descriptor: $0, size: s.size) } ?? base
        let p = NSMutableParagraphStyle(); p.alignment = [.left, .center, .right][min(max(s.alignment, 0), 2)]
        return NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: UIColor(hex: s.color) ?? ink, .paragraphStyle: p])
    }
    /// Altezza che serve al testo a questa larghezza.
    static func textSize(_ t: String, _ s: TextStyle, width: CGFloat) -> CGSize {
        let b = text(t.isEmpty ? " " : t, s, ink: .black).boundingRect(with: CGSize(width: width - padding * 2, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return CGSize(width: ceil(b.width) + padding * 2, height: ceil(b.height) + padding * 2)
    }
    static func latex(_ t: String, size: CGFloat, color: UIColor) -> UIImage? {
        let m = MTMathImage(latex: t, fontSize: size, textColor: color)
        let (e, im) = m.asImage()
        return e == nil ? im : nil
    }
    static func latexError(_ t: String) -> String? {
        let (e, im) = MTMathImage(latex: t, fontSize: 20, textColor: .black).asImage()
        return e?.localizedDescription ?? (im == nil ? String(localized: "Formula vuota") : nil)
    }
    static func fit(_ s: CGSize, in r: CGRect) -> CGRect {
        guard s.width > 0, s.height > 0 else { return r }
        let k = min(r.width / s.width, r.height / s.height)
        return CGRect(center: r.mid, size: CGSize(width: s.width * k, height: s.height * k))
    }

    private static func symbol(_ n: String, _ c: UIColor, _ r: CGRect) {
        guard let im = UIImage(systemName: n, withConfiguration: UIImage.SymbolConfiguration(pointSize: max(r.height, 1)))?.withTintColor(c, renderingMode: .alwaysOriginal) else { return }
        im.draw(in: fit(im.size, in: r))
    }
    private static func missing(_ r: CGRect, _ ctx: CGContext, _ s: String) {
        ctx.setFillColor(UIColor.systemGray5.cgColor); ctx.fill(r)
        symbol(s, .systemGray, CGRect(center: r.mid, size: CGSize(width: min(48, r.width / 2), height: min(48, r.height / 2))))
    }
    private static func table(_ rows: [[String]], _ r: CGRect, _ ctx: CGContext, _ ink: UIColor) {
        let cols = rows.map(\.count).max() ?? 0
        guard cols > 0 else { return }
        let w = r.width / CGFloat(cols), h = r.height / CGFloat(rows.count)
        ctx.setFillColor(ink.withAlphaComponent(0.07).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: r.width, height: h))
        ctx.setStrokeColor(ink.withAlphaComponent(0.45).cgColor); ctx.setLineWidth(1)
        for i in 0...rows.count { let y = min(max(CGFloat(i) * h, 0.5), r.height - 0.5); ctx.strokeLineSegments(between: [CGPoint(x: 0, y: y), CGPoint(x: r.width, y: y)]) }
        for i in 0...cols { let x = min(max(CGFloat(i) * w, 0.5), r.width - 0.5); ctx.strokeLineSegments(between: [CGPoint(x: x, y: 0), CGPoint(x: x, y: r.height)]) }
        for (i, row) in rows.enumerated() { for (j, t) in row.enumerated() {
            text(t, TextStyle(size: min(16, h * 0.55), bold: i == 0), ink: ink).draw(with: CGRect(x: CGFloat(j) * w + 6, y: CGFloat(i) * h + 5, width: w - 12, height: h - 8), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        } }
    }
    private static func card(_ r: CGRect, _ ctx: CGContext, _ dark: Bool) {
        let p = UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 12)
        UIColor(white: dark ? 0.16 : 0.97, alpha: 1).setFill(); p.fill(); UIColor(white: 0.5, alpha: 0.35).setStroke(); p.stroke()
    }
    private static func link(_ l: LinkCard, _ r: CGRect, _ ctx: CGContext, _ assets: Assets, _ dark: Bool) {
        card(r, ctx, dark)
        let ink: UIColor = dark ? .white : .black
        var x: CGFloat = 12
        if let b = l.image, let im = assets.image(b, maxPixel: 512) {
            let box = CGRect(x: 0, y: 0, width: r.height, height: r.height)
            ctx.saveGState(); UIBezierPath(roundedRect: r, cornerRadius: 12).addClip(); ctx.clip(to: box)
            let k = max(box.width / im.size.width, box.height / im.size.height)
            im.draw(in: CGRect(center: box.mid, size: CGSize(width: im.size.width * k, height: im.size.height * k))); ctx.restoreGState()
            x = r.height + 12
        }
        let w = r.width - x - 12
        text(l.title, TextStyle(size: 16, bold: true), ink: ink).draw(with: CGRect(x: x, y: 12, width: w, height: r.height - 40), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        text(l.url.host() ?? l.url.absoluteString, TextStyle(size: 13), ink: .systemBlue).draw(with: CGRect(x: x, y: r.height - 26, width: w, height: 18), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
    }
    private static func audio(_ a: AudioClip, _ r: CGRect, _ ctx: CGContext, _ dark: Bool) {
        card(r, ctx, dark)
        symbol("waveform", .systemRed, CGRect(x: 12, y: 12, width: 24, height: min(24, r.height - 24)))
        let ink: UIColor = dark ? .white : .black
        text(String(localized: "Audio  ") + duration(a.duration), TextStyle(size: 15, bold: true), ink: ink).draw(at: CGPoint(x: 46, y: 14))
        if !a.transcript.isEmpty, r.height > 56 {
            text(a.transcript, TextStyle(size: 13), ink: ink.withAlphaComponent(0.75)).draw(with: CGRect(x: 12, y: 42, width: r.width - 24, height: r.height - 50), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
        }
    }
    static func duration(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}
