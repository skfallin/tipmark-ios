import UIKit
import PencilKit

/// Trascinamento con un solo tocco. Se arriva un secondo dito si ritira e lascia scorrere la tela.
final class ToolGesture: UIGestureRecognizer {
    private(set) var points: [CGPoint] = []
    private(set) var start = CGPoint.zero
    private var touch: UITouch?
    /// Parte appena la penna tocca, senza aspettare che si muova: serve per scrivere, punti compresi.
    var eager = false
    var isPen: Bool { touch?.type == .pencil }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent) {
        guard touch == nil, t.count == 1 else { t.forEach { ignore($0, for: e) }; state = state == .possible ? .failed : .cancelled; return }
        touch = t.first; start = touch!.preciseLocation(in: view); points = [start]
        if eager { state = .began }
    }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent) {
        guard let touch, t.contains(touch) else { return }
        points += (e.coalescedTouches(for: touch) ?? [touch]).map { $0.preciseLocation(in: view) }
        if state == .possible { if touch.preciseLocation(in: view).distance(start) > 3 { state = .began } } else { state = .changed }
    }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent) { if let touch, t.contains(touch) { state = state == .possible ? .failed : .ended } }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent) { state = state == .possible ? .failed : .cancelled }
    override func reset() { touch = nil; points = [] }
    override func location(in v: UIView?) -> CGPoint { guard let view, let p = points.last else { return super.location(in: v) }; return view.convert(p, to: v) }
}

/// Guarda il tratto mentre nasce, senza mai riconoscere nulla: serve alla forma perfetta e al cerchio della gomma.
final class StrokeWatcher: UIGestureRecognizer {
    var onHold: (([CGPoint]) -> Void)?
    /// Dov'è la punta della gomma; `nil` quando si alza.
    var onErase: ((CGPoint?) -> Void)?
    var erasing = false
    private var points: [CGPoint] = [], anchor = CGPoint.zero, timer: Timer?, touch: UITouch?
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent) {
        guard touch == nil, t.count == 1 else { stop(); return }
        touch = t.first; points = [touch!.preciseLocation(in: view)]; anchor = points[0]
        if erasing { onErase?(anchor) }
    }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent) {
        guard let touch, t.contains(touch) else { return }
        points += (e.coalescedTouches(for: touch) ?? [touch]).map { $0.preciseLocation(in: view) }
        if erasing { onErase?(points.last!); return }
        guard points.last!.distance(anchor) > 3 || timer == nil else { return }
        anchor = points.last!; timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { guard let self, self.touch != nil, self.points.count > 6 else { return }; let p = self.points; self.stop(); self.onHold?(p) }
        }
    }
    private func stop() { timer?.invalidate(); timer = nil; touch = nil; points = []; if erasing { onErase?(nil) } }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent) { stop(); state = .failed }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent) { stop(); state = .failed }
    override func reset() { stop() }
}

/// Gesti del palco che non sono scrittura, scorrimento o rotazione.
@MainActor final class StageGestures: NSObject, UIGestureRecognizerDelegate {
    private unowned let stage: LayerStage
    let tool = ToolGesture(), tap = UITapGestureRecognizer(), hold = UILongPressGestureRecognizer(), watch = StrokeWatcher()
    /// Due dita: due tocchi annullano, tre ripetono. I tocchi si contano qui, così l'annulla non aspetta di sapere se arriva il terzo.
    let twin = UITapGestureRecognizer()
    private var taps = 0, lastTap = 0.0, moved = 0
    private let ring = CAShapeLayer()
    private var fingerInk = false

    init(_ s: LayerStage) {
        stage = s; super.init()
        tool.addTarget(self, action: #selector(dragged)); tap.addTarget(self, action: #selector(tapped)); hold.addTarget(self, action: #selector(held))
        hold.minimumPressDuration = 0.5; hold.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        watch.cancelsTouchesInView = false
        twin.numberOfTouchesRequired = 2; twin.allowedTouchTypes = hold.allowedTouchTypes; twin.addTarget(self, action: #selector(twinTapped))
        for g in [tool, tap, hold, watch, twin] as [UIGestureRecognizer] { g.delegate = self; s.addGestureRecognizer(g) }
        watch.onHold = { [weak s] p in guard let s else { return }; s.controller?.perfect(p.map(s.toContent)) }
        ring.lineWidth = 1; ring.opacity = 0; s.layer.addSublayer(ring)
        watch.onErase = { [weak self] in self?.showRing($0) }
    }
    func refresh(finger: Bool, custom: Bool) { fingerInk = finger && !custom; hold.isEnabled = !finger; watch.isEnabled = !custom }

    @objc private func dragged() {
        guard let c = stage.controller else { return }
        // La mano appoggiata non deve far scorrere il foglio sotto la penna.
        stage.canvas.panGestureRecognizer.isEnabled = !(tool.isPen && [.began, .changed].contains(tool.state))
        switch tool.state {
        case .began: c.dragBegan(at: stage.toContent(tool.start)); c.dragMoved(tool.points.map(stage.toContent))
        case .changed: c.dragMoved(tool.points.map(stage.toContent))
        case .ended: c.dragEnded(tool.points.map(stage.toContent), cancelled: false)
        case .cancelled: c.dragEnded([], cancelled: true)
        default: break
        }
    }
    @objc private func tapped() { stage.controller?.tapped(stage.toContent(tap.location(in: stage)), at: tap.location(in: stage.rotor)) }
    @objc private func twinTapped() { twinTap(at: CACurrentMediaTime()) }
    func twinTap(at now: Double) {
        if now - lastTap > 0.45 { taps = 0; moved = 0 }
        taps += 1; lastTap = now
        // Passi rispetto a prima della serie: 2 tocchi −1, 3 tocchi +1, 4 tocchi −2, 6 tocchi −3.
        guard taps == 3 || taps.isMultiple(of: 2) else { return }
        let goal = taps == 3 ? 1 : -taps / 2, before = moved, s = stage.session
        while moved > goal, s.canUndo { s.undoLast(); moved -= 1 }
        while moved < goal, s.canRedo { s.redoLast(); moved += 1 }
        if moved != before { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }
    /// Cerchio leggero sotto la punta mentre si cancella; sfuma quando si alza.
    private func showRing(_ p: CGPoint?) {
        CATransaction.begin(); defer { CATransaction.commit() }
        guard let p else { CATransaction.setAnimationDuration(0.2); ring.opacity = 0; return }
        CATransaction.setDisableActions(true)
        let ink = UIColor.label.resolvedColor(with: stage.traitCollection)
        ring.fillColor = ink.withAlphaComponent(0.08).cgColor; ring.strokeColor = ink.withAlphaComponent(0.35).cgColor
        ring.path = CGPath(ellipseIn: CGRect(center: p, size: CGSize(width: 18, height: 18)), transform: nil); ring.opacity = 1
    }
    @objc private func held() { if hold.state == .began { stage.controller?.held(stage.toContent(hold.location(in: stage))) } }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive t: UITouch) -> Bool {
        guard let c = stage.controller, !(t.view is UITextView) else { return false }
        let pen = c.penOn && t.type == .pencil
        if g === tool {
            // Mentre la penna lavora, gli altri tocchi non c'entrano.
            guard !tool.isPen else { return false }
            if pen || fingerInk && stage.canvas.isDecelerating { stage.halt() }
            let mine = c.claims(t.location(in: stage.rotor), pen: pen); tool.eager = mine && pen && c.steadies; return mine
        }
        if g === tap { return c.linking != nil || !(c.mode == .ink && (pen || fingerInk)) }
        if g === watch { let on = pen || fingerInk; if on { watch.erasing = c.erasesObjects }; return on }
        // Il palmo appoggiato mentre la penna scrive non deve annullare nulla.
        if g === twin { return !tool.isPen && (fingerInk || ![.began, .changed].contains(stage.canvas.drawingGestureRecognizer.state)) }
        return true
    }
    /// Le tele aspettano solo quando il trascinamento è nostro.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy o: UIGestureRecognizer) -> Bool { g === tool && o !== tap && o !== hold && o !== watch && o !== twin && !(o is UIPinchGestureRecognizer) && !(o is UIRotationGestureRecognizer) }
    /// Due dita che toccano si muovono sempre un po': lo zoom che parte non deve mangiarsi il tocco.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { g === watch || o === watch || g === twin || o === twin }
}
