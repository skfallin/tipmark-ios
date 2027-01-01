import SwiftUI

/// Lo schermo collegato mostra la nota aperta, senza strumenti. Senza una nota aperta ripete il telefono.
@MainActor final class Presentation {
    static let shared = Presentation()
    private(set) weak var canvas: CanvasController?
    private(set) var view: PresenterView?
    private var dirty = false, work: Task<Void, Never>?

    func follow(_ c: CanvasController?) { canvas = c; refresh() }
    func connect(_ v: PresenterView) { v.moved = { [weak self] in self?.changed() }; view = v; refresh() }
    /// Chiudendo il Duo la vista nuova può arrivare prima che la vecchia se ne vada.
    func disconnect(_ v: PresenterView) { if view === v { view = nil; refresh() } }
    private func refresh() {
        UIApplication.shared.isIdleTimerDisabled = view != nil && canvas != nil
        view?.image.image = nil; view?.laser.path = nil
        changed()
    }
    func laser(_ p: CGPath) { if let view { view.laser.showLaser(p, zoom: view.scale) } }

    /// La posizione segue subito; il contenuto si ridisegna di continuo finché cambia.
    // shortcut: un tratto si vede a penna alzata, non mentre nasce; servirebbe una seconda tela viva.
    func changed() {
        guard let view, let canvas, view.bounds.width > 0, view.bounds.height > 0 else { return }
        view.place(canvas.stage)
        dirty = true
        guard work == nil else { return }
        work = Task { [weak self] in
            while let self, self.dirty, let v = self.view, let c = self.canvas {
                self.dirty = false
                let r = v.seen, k = min(v.scale * v.traitCollection.displayScale, 2560 / max(r.width, r.height, 1))
                let im = await NoteRenderer.image(c.session.snapshot, rect: r, scale: k, outside: PresenterView.around)
                if self.view === v, self.canvas === c { v.show(im, in: r, around: c.session.content) }
                try? await Task.sleep(for: .milliseconds(80))
            }
            self?.work = nil
        }
    }
}

final class PresenterView: UIView {
    static let around = UIColor(white: 0.9, alpha: 1)
    /// Porta le coordinate della nota sullo schermo.
    let board = UIView(), image = UIImageView(), laser = CAShapeLayer.laser()
    private(set) var scale: CGFloat = 1
    var moved: (() -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true; overrideUserInterfaceStyle = .light
        board.layer.anchorPoint = .zero; addSubview(board); board.addSubview(image); board.layer.addSublayer(laser)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); moved?() }
    func place(_ s: LayerStage) {
        guard s.bounds.width > 0, s.bounds.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        scale = min(bounds.width / s.bounds.width, bounds.height / s.bounds.height) * s.zoom
        let m = s.middle
        board.transform = CGAffineTransform(translationX: bounds.midX, y: bounds.midY).rotated(by: s.rotation).scaledBy(x: scale, y: scale).translatedBy(x: -m.x, y: -m.y)
    }
    /// Area della nota da disegnare, con un margine per gli spostamenti.
    var seen: CGRect { let r = bounds.applying(board.transform.inverted()); return r.insetBy(dx: -r.width * 0.1, dy: -r.height * 0.1) }
    func show(_ im: UIImage?, in r: CGRect, around c: NoteContent) {
        image.frame = r; image.image = im
        backgroundColor = c.layout == .infinite ? UIColor(hex: c.paper.color) ?? .white : Self.around
    }
}

/// RootView lo offre al sistema solo con una nota aperta: altrimenti lo schermo collegato ripete il telefono.
struct PresenterScreen: UIViewRepresentable {
    func makeUIView(context: Context) -> PresenterView { let v = PresenterView(frame: .zero); Presentation.shared.connect(v); return v }
    func updateUIView(_ v: PresenterView, context: Context) {}
    static func dismantleUIView(_ v: PresenterView, coordinator: ()) { Presentation.shared.disconnect(v) }
}
