import UIKit

/// Oggetti di un livello. Ogni oggetto è un'immagine creata in sottofondo; spostarlo non la ricrea.
final class ObjectsView: UIView {
    private struct Key: Equatable { var kind: ObjectKind, size: CGSize, scale: CGFloat, dark: Bool }
    private let assets: Assets
    private var shown: [UUID: (layer: CALayer, key: Key)] = [:]
    private let lines = CAShapeLayer()
    private var near: [CanvasObject] = []
    weak var controller: CanvasController?
    private static let queue = DispatchQueue(label: "tipmark.objects", qos: .userInitiated)

    init(assets: Assets) {
        self.assets = assets; super.init(frame: .zero)
        layer.anchorPoint = .zero; isUserInteractionEnabled = false
        lines.fillColor = nil; lines.lineWidth = 2; lines.strokeColor = MapLayout.edgeColor.cgColor; lines.zPosition = -1
        layer.addSublayer(lines)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Gli oggetti sono immagini: qui VoiceOver li trova, li legge e li usa.
    override var accessibilityElements: [Any]? {
        get {
            near.map { o in
                let e = ObjectElement(accessibilityContainer: self), c = controller
                e.accessibilityLabel = o.spoken; e.accessibilityTraits = .button; e.accessibilityFrameInContainerSpace = o.bounds
                e.use = { c?.use(o.id) }
                e.accessibilityCustomActions = [UIAccessibilityCustomAction(name: String(localized: "Seleziona")) { _ in c?.pick(o.id); return true }, UIAccessibilityCustomAction(name: String(localized: "Elimina")) { _ in c?.pick(o.id); c?.deleteSelection(); return true }]
                return e
            }
        }
        set {}
    }
    /// Gradino di nitidezza per questo zoom, senza superare 4096 pixel.
    static func scale(_ size: CGSize, zoom: CGFloat, screen: CGFloat) -> CGFloat {
        min(screen * pow(2, ceil(log2(max(zoom, 0.1)))), CGFloat(Assets.maxPixel) / max(size.width, size.height, 1))
    }
    func show(_ objects: [CanvasObject], edges: CGPath?, in area: CGRect, zoom: CGFloat, dark: Bool) {
        near = objects.filter { $0.bounds.intersects(area) }
        let ids = Set(near.map(\.id)), screen = max(traitCollection.displayScale, 2)
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        for (id, v) in shown where !ids.contains(id) { v.layer.removeFromSuperlayer(); shown[id] = nil }
        lines.path = edges
        for (i, o) in near.enumerated() {
            let l = shown[o.id]?.layer ?? CALayer()
            l.bounds = CGRect(origin: .zero, size: o.frame.size); l.position = o.frame.mid; l.setAffineTransform(CGAffineTransform(rotationAngle: o.rotation)); l.zPosition = CGFloat(i)
            if l.superlayer == nil { layer.addSublayer(l) }
            let key = Key(kind: o.kind, size: o.frame.size, scale: Self.scale(o.frame.size, zoom: zoom, screen: screen), dark: dark)
            guard shown[o.id]?.key != key else { continue }
            shown[o.id] = (l, key)
            if case .strokes = o.kind { continue }
            let a = assets
            Self.queue.async { [weak self] in
                let f = UIGraphicsImageRendererFormat(); f.scale = key.scale; f.opaque = false
                let im = UIGraphicsImageRenderer(size: key.size, format: f).image { ObjectRenderer.draw(o, assets: a, in: $0.cgContext, dark: dark, scale: key.scale) }
                DispatchQueue.main.async {
                    guard let self, self.shown[o.id]?.key == key else { return }
                    CATransaction.begin(); CATransaction.setDisableActions(true); l.contents = im.cgImage; CATransaction.commit()
                }
            }
        }
    }
}

private final class ObjectElement: UIAccessibilityElement {
    var use: () -> Void = {}
    override func accessibilityActivate() -> Bool { use(); return true }
}
extension CanvasObject {
    /// Come lo legge VoiceOver.
    var spoken: String {
        let name = switch kind {
        case .image: String(localized: "Immagine")
        case .text: node == nil ? String(localized: "Testo") : String(localized: "Nodo")
        case .table: String(localized: "Tabella")
        case .link: String(localized: "Link")
        case .video: String(localized: "Video")
        case .latex: String(localized: "Formula")
        case .audio(let a): String(localized: "Registrazione di \(ObjectRenderer.duration(a.duration))")
        case .tape(_, let shown): shown ? String(localized: "Nastro, scoperto") : String(localized: "Nastro, coperto")
        case .strokes: String(localized: "Nodo scritto a mano")
        }
        let t = texts.filter { !$0.isEmpty }.joined(separator: ", ")
        return t.isEmpty ? name : "\(name): \(t)"
    }
}
extension CanvasController {
    /// Doppio tocco di VoiceOver: apre l'oggetto, o mostra il suo menu se non c'è nulla da aprire.
    func use(_ id: UUID) {
        guard let o = object(id) else { return }
        if case .tape = o.kind { flip(o); return }
        if case .audio = o.kind { play(id); return }
        guard editable(o) else { return }
        if !open(o) { pick(id, menu: true) }
    }
    func pick(_ id: UUID, menu: Bool = false) { if let o = object(id), editable(o) { select(Selection(objects: [id]).completed(in: session.state), menu: menu) } }
    private func editable(_ o: CanvasObject) -> Bool { !session.readOnly && session.content.layers.first { $0.id == o.layer }?.locked != true }
    func flip(_ o: CanvasObject) {
        guard case .tape(let color, let shown) = o.kind else { return }
        session.quiet { n in if let i = n.objects.firstIndex(where: { $0.id == o.id }) { n.objects[i].kind = .tape(color: color, revealed: !shown) } }
    }
}
