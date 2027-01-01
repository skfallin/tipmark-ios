import UIKit

enum PaperMark: Equatable {
    enum Weight { case light, strong, accent }
    case line(CGPoint, CGPoint, Weight)
    /// Fila di puntini: y, da x, a x, passo.
    case dots(CGFloat, CGFloat, CGFloat, CGFloat)
    case text(String, CGPoint, CGFloat)
}

/// La stessa carta a schermo e in esportazione.
enum PaperRenderer {
    static let days = [String(localized: "Lunedì"), String(localized: "Martedì"), String(localized: "Mercoledì"), String(localized: "Giovedì"), String(localized: "Venerdì"), String(localized: "Sabato"), String(localized: "Domenica")]

    /// `every` salta righe quando si è molto lontani.
    static func marks(_ p: Paper, page: CGRect, visible: CGRect, every: Int = 1) -> [PaperMark] {
        let v = page.intersection(visible)
        guard !v.isNull, !v.isEmpty, p.style != .blank else { return [] }
        let s = max(p.spacing, 8), step = s * CGFloat(max(every, 1))
        var out: [PaperMark] = []
        func h(_ y: CGFloat, _ w: PaperMark.Weight = .light, _ a: CGFloat? = nil, _ b: CGFloat? = nil) {
            let x0 = max(a ?? page.minX, v.minX), x1 = min(b ?? page.maxX, v.maxX)
            if y >= v.minY, y <= v.maxY, x1 > x0 { out.append(.line(CGPoint(x: x0, y: y), CGPoint(x: x1, y: y), w)) }
        }
        func col(_ x: CGFloat, _ w: PaperMark.Weight = .light, _ a: CGFloat? = nil, _ b: CGFloat? = nil) {
            let y0 = max(a ?? page.minY, v.minY), y1 = min(b ?? page.maxY, v.maxY)
            if x >= v.minX, x <= v.maxX, y1 > y0 { out.append(.line(CGPoint(x: x, y: y0), CGPoint(x: x, y: y1), w)) }
        }
        func text(_ t: String, _ q: CGPoint, _ size: CGFloat) { if v.insetBy(dx: -200, dy: -40).contains(q) { out.append(.text(t, q, size)) } }
        /// Multipli del passo dentro la parte visibile, contati dal bordo della pagina.
        func ticks(_ from: CGFloat, _ lo: CGFloat, _ hi: CGFloat, _ d: CGFloat) -> [CGFloat] {
            guard hi >= lo else { return [] }
            let a = max(1, Int(((lo - from) / d).rounded(.up))), b = Int(((hi - from) / d).rounded(.down))
            return b >= a ? (a...b).map { from + CGFloat($0) * d } : []
        }
        switch p.style {
        case .blank: break
        case .lines: ticks(page.minY, v.minY, v.maxY, step).forEach { h($0) }
        case .grid:
            ticks(page.minY, v.minY, v.maxY, step).forEach { h($0) }; ticks(page.minX, v.minX, v.maxX, step).forEach { col($0) }
        case .dots:
            let xs = ticks(page.minX, v.minX, v.maxX, step)
            if let a = xs.first, let b = xs.last { ticks(page.minY, v.minY, v.maxY, step).forEach { out.append(.dots($0, a, b, step)) } }
        case .cornell:
            let left = page.minX + page.width * 0.28, bottom = page.maxY - min(page.height * 0.2, 220), top = page.minY + 90
            for y in ticks(top, max(v.minY, top), min(v.maxY, bottom - 1), s) { h(y, .light, left) }
            h(top, .accent); col(left, .accent, top, bottom); h(bottom, .accent)
        case .weekly:
            let top = page.minY + 70, rh = (page.height - 70) / 7
            for (i, d) in days.enumerated() {
                let y = top + CGFloat(i) * rh
                h(y, .strong); text(d, CGPoint(x: page.minX + 16, y: y + 10), 15)
                for l in ticks(y + 20, max(v.minY, y), min(v.maxY, y + rh - 4), s) { h(l, .light, page.minX + 130, page.maxX - 16) }
            }
        case .monthly:
            let top = page.minY + 100, w = page.width / 7, rh = (page.height - 100) / 6
            for (i, d) in days.enumerated() { text(String(d.prefix(3)), CGPoint(x: page.minX + CGFloat(i) * w + 10, y: top - 24), 13); if i > 0 { col(page.minX + CGFloat(i) * w, .light, top) } }
            for i in 0..<6 { h(top + CGFloat(i) * rh, i == 0 ? .strong : .light) }
        case .staff, .tablature:
            let n = p.style == .staff ? 5 : 6, gap = s / 3, block = gap * CGFloat(n - 1) + s * 2
            let a = max(0, Int((v.minY - page.minY - s) / block) - 1), b = Int((v.maxY - page.minY) / block) + 1
            for k in stride(from: a, through: b, by: max(every, 1)) {
                let y = page.minY + s + CGFloat(k) * block
                if y + gap * CGFloat(n - 1) <= page.maxY - 8 { for i in 0..<n { h(y + CGFloat(i) * gap, .strong, page.minX + 24, page.maxX - 24) } }
            }
        case .calligraphy:
            // Ascendente, altezza della x, base, discendente.
            let block = s * 4
            let a = max(0, Int((v.minY - page.minY) / block) - 1), b = Int((v.maxY - page.minY) / block) + 1
            for k in stride(from: a, through: b, by: max(every, 1)) {
                let y = page.minY + s + CGFloat(k) * block
                guard y + s * 3 <= page.maxY else { continue }
                h(y); h(y + s, .light); h(y + 2 * s, .strong); h(y + 3 * s)
            }
        }
        return out
    }

    /// Ogni quante righe disegnare perché restino leggibili a questo zoom.
    static func every(_ p: Paper, zoom: CGFloat) -> Int { var k = 1; while p.spacing * zoom * CGFloat(k) < 9 && k < 64 { k *= 2 }; return k }

    static func lineColor(_ p: Paper, dark: Bool) -> UIColor {
        UIColor(hex: p.lineColor) ?? (dark || isDark(p) ? UIColor(white: 1, alpha: 0.2) : UIColor(red: 0.32, green: 0.42, blue: 0.56, alpha: 0.32))
    }
    static func isDark(_ p: Paper) -> Bool { var w: CGFloat = 1; UIColor(hex: p.color)?.getWhite(&w, alpha: nil); return w < 0.4 }
    static func width(_ w: PaperMark.Weight) -> CGFloat { switch w { case .light: 1; case .strong: 1.4; case .accent: 1.8 } }

    static func draw(_ p: Paper, page: CGRect, visible: CGRect, in ctx: CGContext, dark: Bool = false) {
        let c = lineColor(p, dark: dark)
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.setStrokeColor(c.cgColor); ctx.setFillColor(c.withAlphaComponent(min(1, c.cgColor.alpha * 1.8)).cgColor)
        for m in marks(p, page: page, visible: visible) {
            switch m {
            case .line(let a, let b, let w): ctx.setLineWidth(width(w)); ctx.strokeLineSegments(between: [a, b])
            case .dots(let y, let a, let b, let d): var x = a; while x <= b + 0.5 { ctx.fillEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4)); x += d }
            case .text(let t, let q, let z):
                UIGraphicsPushContext(ctx)
                (t as NSString).draw(at: q, withAttributes: [.font: UIFont.systemFont(ofSize: z, weight: .medium), .foregroundColor: c.withAlphaComponent(0.8)])
                UIGraphicsPopContext()
            }
        }
    }
}

extension PaperStyle {
    var title: String {
        switch self {
        case .blank: String(localized: "Bianca"); case .lines: String(localized: "Righe"); case .grid: String(localized: "Quadretti"); case .dots: String(localized: "Puntini"); case .cornell: String(localized: "Cornell")
        case .weekly: String(localized: "Settimana"); case .monthly: String(localized: "Mese"); case .staff: String(localized: "Pentagramma"); case .tablature: String(localized: "Tablatura"); case .calligraphy: String(localized: "Calligrafia")
        }
    }
    /// Schemi che hanno senso solo su una pagina di dimensione fissa.
    var needsPage: Bool { [.cornell, .weekly, .monthly].contains(self) }
}
