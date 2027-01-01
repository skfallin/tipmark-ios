import UIKit

/// Riquadro con maniglie, in coordinate della nota.
struct Box: Equatable {
    var rect: CGRect
    var angle: CGFloat = 0
    var right = false, bottom = false, turn = true
    /// In senso orario da in alto a sinistra.
    var corners: [CGPoint] {
        let t = CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: angle).translatedBy(x: -rect.midX, y: -rect.midY)
        return [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)].map { $0.applying(t) }
    }
}
enum Grip: Equatable { case body, corner(Int), right, bottom, turn }

struct CompassTool: Equatable { var center: CGPoint; var radius: CGFloat }

/// Maniglie, puntine, cornice e compasso: solo disegno, in punti di schermo. I tocchi li gestisce `StageGestures`.
final class ChromeView: UIView {
    /// Oggetti nascosti dalla tela perché li si sta trascinando.
    var lifted: Set<UUID> = []
    var box: Box? { didSet { if box != oldValue { redraw() } } }
    /// Spostamento in corso del riquadro.
    var live = CGAffineTransform.identity { didSet { redraw() } }
    var frameBox: Box? { didSet { if frameBox != oldValue { redraw() } } }
    var compass: CompassTool? { didSet { if compass != oldValue { redraw() } } }
    var pins: [Pin] = [] { didSet { if pins != oldValue { makePins() } } }
    /// Bottoni per chiudere e aprire i rami di una mappa.
    var knobs: [MapKnob] = [] { didSet { if knobs != oldValue { makeKnobs() } } }
    var highlight: [CGRect] = [] { didSet { redraw() } }
    /// Il risultato su cui ci si trova.
    var current: CGRect? { didSet { redraw() } }
    /// Tratti che si illuminano durante l'ascolto.
    var glow: [UIBezierPath] = [] { didSet { redraw() } }

    private var t = CGAffineTransform.identity, rotation: CGFloat = 0
    private let shade = CAShapeLayer(), outline = CAShapeLayer(), dots = CAShapeLayer(), ring = CAShapeLayer(), marks = CAShapeLayer(), here = CAShapeLayer(), glowing = CAShapeLayer()
    private var pinViews: [UUID: UIView] = [:], knobViews: [UILabel] = []

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        for l in [glowing, marks, here, shade, ring, outline, dots] { l.fillColor = nil; l.lineWidth = 1.5; layer.addSublayer(l) }
        shade.fillRule = .evenOdd; shade.fillColor = UIColor.black.withAlphaComponent(0.35).cgColor
        glowing.lineWidth = 12; glowing.lineCap = .round; glowing.lineJoin = .round
        outline.lineDashPattern = [6, 4]
        dots.shadowOpacity = 0.2; dots.shadowRadius = 2; dots.shadowOffset = .zero
        tint()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: ChromeView, _) in v.tint() }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func tintColorDidChange() { super.tintColorDidChange(); tint() }
    private func tint() {
        let c = tintColor.resolvedColor(with: traitCollection).cgColor
        outline.strokeColor = c; dots.strokeColor = c; dots.fillColor = UIColor.white.cgColor; ring.strokeColor = c
        marks.fillColor = UIColor.systemYellow.withAlphaComponent(0.4).cgColor
        glowing.strokeColor = UIColor.systemOrange.withAlphaComponent(0.45).cgColor
        here.fillColor = UIColor.systemOrange.withAlphaComponent(0.45).cgColor
    }

    func follow(_ t: CGAffineTransform, rotation: CGFloat) { self.t = t; self.rotation = rotation; redraw() }

    private func screen(_ b: Box, _ m: CGAffineTransform = .identity) -> [CGPoint] { b.corners.map { $0.applying(m).applying(t) } }
    private func turnPoint(_ q: [CGPoint]) -> CGPoint {
        let top = (q[0] + q[1]) * 0.5, low = (q[2] + q[3]) * 0.5, d = top - low, n = max(hypot(d.x, d.y), 1)
        return top + d * (30 / n)
    }
    private func redraw() {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        let line = UIBezierPath(), grips = UIBezierPath(), dim = UIBezierPath()
        func add(_ q: [CGPoint], _ b: Box) {
            line.move(to: q[0]); q.dropFirst().forEach { line.addLine(to: $0) }; line.close()
            for p in q { grips.append(UIBezierPath(ovalIn: CGRect(center: p, size: CGSize(width: 12, height: 12)))) }
            if b.right { grips.append(UIBezierPath(ovalIn: CGRect(center: (q[1] + q[2]) * 0.5, size: CGSize(width: 10, height: 10)))) }
            if b.bottom { grips.append(UIBezierPath(ovalIn: CGRect(center: (q[2] + q[3]) * 0.5, size: CGSize(width: 10, height: 10)))) }
            if b.turn { let p = turnPoint(q); line.move(to: (q[0] + q[1]) * 0.5); line.addLine(to: p); grips.append(UIBezierPath(ovalIn: CGRect(center: p, size: CGSize(width: 14, height: 14)))) }
        }
        if let f = frameBox {
            let q = screen(f); add(q, f)
            dim.append(UIBezierPath(rect: bounds)); dim.move(to: q[0]); q.dropFirst().forEach { dim.addLine(to: $0) }; dim.close()
        }
        if let b = box { add(screen(b, live), b) }
        outline.path = line.cgPath; dots.path = grips.cgPath; shade.path = dim.cgPath
        let r = UIBezierPath()
        if let c = compass {
            let o = c.center.applying(t), k = c.radius * t.a
            r.append(UIBezierPath(ovalIn: CGRect(center: o, size: CGSize(width: 2 * k, height: 2 * k))))
            r.move(to: o); r.addLine(to: CGPoint(x: o.x + k, y: o.y))
            r.append(UIBezierPath(ovalIn: CGRect(center: o, size: CGSize(width: 16, height: 16))))
            r.append(UIBezierPath(ovalIn: CGRect(center: CGPoint(x: o.x + k, y: o.y), size: CGSize(width: 22, height: 22))))
        }
        ring.path = r.cgPath
        let h = UIBezierPath()
        func mark(_ a: CGRect) -> UIBezierPath { UIBezierPath(roundedRect: a.applying(t).insetBy(dx: -2, dy: 0), cornerRadius: 4) }
        for a in highlight where a != current { h.append(mark(a)) }
        marks.path = h.cgPath; here.path = current.map { mark($0).cgPath }
        let g = UIBezierPath(); glow.forEach(g.append); g.apply(t); glowing.path = g.cgPath
        placePins()
    }
    /// Quale maniglia c'è sotto il dito, in punti del rotore.
    func grip(at p: CGPoint, of b: Box) -> Grip? {
        let q = screen(b), side = min(q[0].distance(q[1]), q[1].distance(q[2])), near = min(24, max(12, side / 3))
        if b.turn, turnPoint(q).distance(p) < 24 { return .turn }
        if let i = q.indices.min(by: { q[$0].distance(p) < q[$1].distance(p) }), q[i].distance(p) < near { return .corner(i) }
        if b.right, ((q[1] + q[2]) * 0.5).distance(p) < near { return .right }
        if b.bottom, ((q[2] + q[3]) * 0.5).distance(p) < near { return .bottom }
        let path = UIBezierPath(); path.move(to: q[0]); q.dropFirst().forEach { path.addLine(to: $0) }; path.close()
        return path.contains(p) ? .body : nil
    }
    /// Riquadro sullo schermo, per appoggiarci il menu.
    func screenRect(of b: Box) -> CGRect { let q = screen(b); return q.dropFirst().reduce(CGRect(origin: q[0], size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) } }

    // MARK: rami
    private func makeKnobs() {
        knobViews.forEach { $0.removeFromSuperview() }
        knobViews = knobs.map { k in
            let l = UILabel(frame: CGRect(x: 0, y: 0, width: 22, height: 22))
            l.text = k.collapsed ? "\(k.count)" : "−"; l.textAlignment = .center; l.font = .systemFont(ofSize: k.count > 99 && k.collapsed ? 9 : 12, weight: .semibold)
            l.textColor = k.collapsed ? .white : .secondaryLabel; l.backgroundColor = k.collapsed ? MapLayout.edgeColor : .secondarySystemBackground
            l.layer.cornerRadius = 11; l.clipsToBounds = true
            l.isAccessibilityElement = true; l.accessibilityTraits = .button; l.accessibilityLabel = k.collapsed ? String(localized: "Apri il ramo, \(k.count) nodi") : String(localized: "Chiudi il ramo, \(k.count) nodi")
            addSubview(l); return l
        }
        placePins()
    }
    private func spot(_ k: MapKnob) -> CGPoint { k.point.applying(t.concatenating(CGAffineTransform(translationX: k.left ? -14 : 14, y: 0))) }
    func knob(at p: CGPoint) -> UUID? { t.a < 0.35 ? nil : knobs.last { spot($0).distance(p) < 20 }?.id }

    // MARK: puntine
    private func makePins() {
        pinViews.values.forEach { $0.removeFromSuperview() }; pinViews = [:]
        for p in pins {
            let v = UIView(frame: CGRect(x: 0, y: 0, width: 28, height: 28))
            let i = UIImageView(image: UIImage(systemName: "mappin.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24).applying(UIImage.SymbolConfiguration(paletteColors: [.white, UIColor(hex: p.color) ?? .systemRed]))))
            i.frame = v.bounds; i.contentMode = .center; v.addSubview(i)
            if !p.name.isEmpty {
                let l = UILabel(); l.text = " \(p.name) "; l.font = .preferredFont(forTextStyle: .caption1); l.textColor = .label
                l.backgroundColor = .secondarySystemBackground.withAlphaComponent(0.85); l.layer.cornerRadius = 5; l.clipsToBounds = true
                l.sizeToFit(); l.frame = CGRect(x: 30, y: 14 - l.bounds.height / 2 - 1, width: min(l.bounds.width, 160), height: l.bounds.height + 2); v.addSubview(l)
            }
            addSubview(v); pinViews[p.id] = v
        }
        placePins()
    }
    private func placePins() {
        for (k, v) in zip(knobs, knobViews) { v.isHidden = t.a < 0.35 || lifted.contains(k.id); v.center = spot(k); v.transform = CGAffineTransform(rotationAngle: -rotation) }
        for p in pins { guard let v = pinViews[p.id] else { continue }; v.center = p.point.applying(t); v.transform = CGAffineTransform(rotationAngle: -rotation) }
    }
    func pin(at p: CGPoint) -> Pin? { pins.last { $0.point.applying(t).distance(p) < 22 } }
}
