import UIKit
import PencilKit

/// Tela di PencilKit senza annulla proprio: lo tiene la nota, insieme agli oggetti.
final class InkCanvas: PKCanvasView {
    var history: UndoManager?
    override var undoManager: UndoManager? { history }
    override func canPerformAction(_ a: Selector, withSender s: Any?) -> Bool { false }
    override var canBecomeFirstResponder: Bool { false }
    /// PencilKit fonde un disegno con le versioni da cui deriva: dopo un annulla, il tratto seguente farebbe tornare quelli tolti.
    /// Ricostruito dai suoi tratti, il disegno non ha più parenti.
    func load(_ d: PKDrawing) {
        let new = d.strokes, old = Dictionary(drawing.strokes.map { ($0.id, $0) }) { a, _ in a }
        // PencilKit non ridisegna un tratto che conosce già, anche se è stato spostato o ricolorato: prima va tolto.
        let changed = Set(new.filter { n in old[n.id].map { $0.transform != n.transform || $0.ink.color != n.ink.color } == true }.map(\.id))
        if !changed.isEmpty { drawing = PKDrawing(strokes: new.filter { !changed.contains($0.id) }) }
        drawing = PKDrawing(strokes: new)
    }
    override func didMoveToWindow() { super.didMoveToWindow(); quietSelection() }
    /// Spegne la selezione propria di PencilKit (tocchi, lazo, menu «Seleziona tutto»): ci sono i nostri. Restano scrittura e scorrimento.
    func quietSelection() {
        func quiet(_ v: UIView) {
            for g in v.gestureRecognizers ?? [] where g is UITapGestureRecognizer || g is UILongPressGestureRecognizer || g is UIPanGestureRecognizer { g.isEnabled = false }
            v.subviews.forEach(quiet)
        }
        subviews.forEach(quiet)
    }
}

/// Fa funzionare i pulsanti della tavolozza con l'annulla della nota, ignorando quello che la tela vorrebbe registrare.
final class NoteUndo: UndoManager {
    private weak var session: NoteSession?
    private let real: UndoManager
    private var watch: NSObjectProtocol?
    init(_ s: NoteSession) {
        session = s; real = s.undo
        super.init(); disableUndoRegistration()
        watch = NotificationCenter.default.addObserver(forName: nil, object: real, queue: nil) { [weak self] n in
            DispatchQueue.main.async { if let self { NotificationCenter.default.post(name: n.name, object: self) } }
        }
    }
    deinit { if let watch { NotificationCenter.default.removeObserver(watch) } }
    override var canUndo: Bool { real.canUndo }
    override var canRedo: Bool { real.canRedo }
    override func undo() { MainActor.assumeIsolated { session?.undoLast() } }
    override func redo() { MainActor.assumeIsolated { session?.redoLast() } }
}

/// Livelli impilati: per ciascuno gli oggetti e sopra una tela trasparente. Lavora solo quella attiva, le altre la seguono.
final class LayerStage: UIView, PKCanvasViewDelegate, UIGestureRecognizerDelegate {
    static let zooms: ClosedRange<CGFloat> = 0.1...5
    let session: NoteSession
    weak var controller: CanvasController?

    private(set) var active: UUID
    private(set) var zoom: CGFloat = 1
    private(set) var offset = CGPoint.zero
    private(set) var rotation: CGFloat = 0

    /// Contiene tutto; ruota lui. È più grande dello schermo solo quando è ruotato.
    let rotor = UIView()
    private let paper: PaperView
    private var rows: [UUID: Row] = [:]
    let tapes: ObjectsView
    /// Aiuti temporanei in coordinate della nota.
    let guides = UIView()
    /// Maniglie e puntine, in punti di schermo.
    let chrome = ChromeView()
    private(set) var gestures: StageGestures!
    private var layerIDs: [UUID] = []
    private var pageRects: [CGRect] = []
    private var turn = 0
    private var prepared = CGRect.null, preparedZoom: CGFloat = 0
    private var placed = false, following = false
    private var flight: CADisplayLink?, fly: ((CFTimeInterval) -> Bool)?

    final class Row {
        let objects: ObjectsView, canvas = InkCanvas()
        var shown = -1, base: (z: CGFloat, o: CGPoint) = (1, .zero), used = false, fresh = false, strokes = 0
        init(assets: Assets) { objects = ObjectsView(assets: assets) }
    }

    init(session: NoteSession) {
        self.session = session; active = session.content.activeLayer
        paper = PaperView(); tapes = ObjectsView(assets: session.assets)
        super.init(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        clipsToBounds = true
        addSubview(rotor)
        rotor.addSubview(paper); rotor.addSubview(tapes); rotor.addSubview(guides); rotor.addSubview(chrome)
        guides.layer.anchorPoint = .zero; guides.isUserInteractionEnabled = false; chrome.isUserInteractionEnabled = false
        let spin = UIRotationGestureRecognizer(target: self, action: #selector(spin(_:))); spin.delegate = self; addGestureRecognizer(spin)
        gestures = StageGestures(self)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (s: LayerStage, _) in s.reload(force: true); s.controller?.palette.picker.overrideUserInterfaceStyle = s.traitCollection.userInterfaceStyle }
        reload()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFirstResponder: Bool { true }
    override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { Task { controller?.appeared() } } }
    private lazy var history = NoteUndo(session)
    override var undoManager: UndoManager? { history }
    var canvas: InkCanvas { rows[active]!.canvas }
    func canvas(_ id: UUID) -> InkCanvas? { rows[id]?.canvas }

    // MARK: stato → vista
    func reload(force: Bool = false) {
        uncover()
        let s = session.state, c = s.content
        let p = c.paper
        overrideUserInterfaceStyle = c.style
        let ids = c.layers.map(\.id), hidden = MapLayout.hidden(c.objects)
        if ids != layerIDs {
            for (id, r) in rows where !ids.contains(id) { r.canvas.removeFromSuperview(); r.objects.removeFromSuperview(); rows[id] = nil }
            for id in ids {
                let r = rows[id] ?? make(id)
                rotor.insertSubview(r.objects, belowSubview: tapes); rotor.insertSubview(r.canvas, belowSubview: tapes)
            }
            layerIDs = ids
        }
        for l in c.layers {
            let r = rows[l.id]!
            r.canvas.isHidden = l.hidden; r.objects.isHidden = l.hidden
            let rev = s.revision[l.id]! &+ (hidden.isEmpty ? 0 : hidden.hashValue)
            if r.shown != rev || force {
                r.used = false; r.shown = rev
                r.canvas.load(MapLayout.visibleInk(s[l.id], c.objects)); r.strokes = r.canvas.drawing.strokes.count
            }
        }
        let rects = PageLayout.rects(s)
        let moved = rects != pageRects
        pageRects = rects
        if active != c.activeLayer || !placed { activate(c.activeLayer) }
        refreshTools()
        paper.set(c, rects: rects, session: session, dark: traitCollection.userInterfaceStyle == .dark)
        if moved { resize() }
        prepared = .null; follow()
    }
    private func make(_ id: UUID) -> Row {
        let r = Row(assets: session.assets), c = r.canvas
        c.isOpaque = false; c.backgroundColor = .clear; c.contentInsetAdjustmentBehavior = .never
        c.minimumZoomScale = Self.zooms.lowerBound; c.maximumZoomScale = Self.zooms.upperBound
        // L'elastico porterebbe la tela attiva oltre un limite che le altre non superano.
        c.bouncesZoom = false
        c.showsVerticalScrollIndicator = false; c.showsHorizontalScrollIndicator = false; c.scrollsToTop = false
        c.isUserInteractionEnabled = false; c.accessibilityLabel = String(localized: "Tela")
        c.bounds = rotor.bounds; c.center = rotor.bounds.mid
        rows[id] = r
        reset(r); return r
    }
    private func activate(_ id: UUID) {
        rows[active]?.canvas.delegate = nil; rows[active]?.canvas.isUserInteractionEnabled = false; rows[active]?.canvas.isRulerActive = false
        active = id
        guard let r = rows[id] else { return }
        reset(r); r.canvas.delegate = self; r.canvas.history = history; r.canvas.topEdgeEffect.isHidden = true; r.canvas.isUserInteractionEnabled = true
        controller?.applyTool(); resize()
    }
    func refreshTools() {
        let c = canvas, finger = controller?.fingerWrites ?? false, on = controller?.penOn ?? true, custom = controller?.mode != .ink
        c.quietSelection()
        c.drawingPolicy = finger ? .anyInput : .pencilOnly
        c.drawingGestureRecognizer.isEnabled = on && !custom && session.canDraw(on: active)
        c.panGestureRecognizer.allowedTouchTypes = ([.direct, .indirectPointer] + (on ? [] : [.pencil]) as [UITouch.TouchType]).map { NSNumber(value: $0.rawValue) }
        gestures?.refresh(finger: finger, custom: custom)
        c.panGestureRecognizer.minimumNumberOfTouches = finger && (custom || c.drawingGestureRecognizer.isEnabled) ? 2 : 1
    }

    // MARK: geometria
    var extent: CGSize {
        session.content.layout == .infinite ? CGSize(width: NoteContent.side, height: NoteContent.side)
            : CGSize(width: pageRects.map(\.maxX).max() ?? 1, height: pageRects.map(\.maxY).max() ?? 1)
    }
    var pages: [CGRect] { pageRects }
    var middle: CGPoint { CGPoint(x: (offset.x + rotor.bounds.width / 2) / zoom, y: (offset.y + rotor.bounds.height / 2) / zoom) }
    /// Trasformazione da coordinate della nota a quelle del rotore.
    var contentTransform: CGAffineTransform { CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: -offset.x, ty: -offset.y) }
    func toContent(_ p: CGPoint) -> CGPoint { rotor.convert(p, from: self).applying(contentTransform.inverted()) }
    func fromContent(_ p: CGPoint) -> CGPoint { rotor.convert(p.applying(contentTransform), to: self) }
    var visibleRect: CGRect { rotor.convert(bounds, from: self).applying(contentTransform.inverted()) }
    /// Zoom che fa stare la pagina in larghezza.
    var fitZoom: CGFloat { session.content.layout == .infinite ? 1 : min(max((bounds.width - 16) / max(extent.width, 1), 0.2), 2) }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let c = middle
        layoutRotor()
        if !placed {
            placed = true
            let v = session.viewport
            let z = v.map { CGFloat($0.zoom) } ?? fitZoom
            rotation = v.map { CGFloat($0.rotation) } ?? 0; layoutRotor()
            let start = session.content.layout == .infinite ? CGPoint(x: NoteContent.side / 2, y: NoteContent.side / 2)
                : CGPoint(x: extent.width / 2, y: (bounds.height / 2 - safeAreaInsets.top - 8) / z)
            place(v?.center ?? start, z)
        } else { place(c, zoom) }
    }
    override func safeAreaInsetsDidChange() { super.safeAreaInsetsDidChange(); resize() }
    private func layoutRotor() {
        rotor.transform = .identity
        let side = hypot(bounds.width, bounds.height)
        rotor.bounds = rotation == 0 ? CGRect(origin: .zero, size: bounds.size) : CGRect(x: 0, y: 0, width: side, height: side)
        rotor.center = bounds.mid
        rotor.transform = CGAffineTransform(rotationAngle: rotation)
        paper.frame = rotor.bounds; chrome.frame = rotor.bounds
        for r in rows.values where r.canvas.bounds.size != rotor.bounds.size { r.canvas.transform = .identity; r.canvas.frame = rotor.bounds; r.base = (r.canvas.zoomScale, r.canvas.contentOffset) }
    }
    /// Spazio di scorrimento della tela attiva.
    private func resize() {
        guard placed else { return }
        let c = canvas, z = c.zoomScale, e = extent, size = CGSize(width: e.width * z, height: e.height * z)
        if abs(c.contentSize.width - size.width) > 0.5 || abs(c.contentSize.height - size.height) > 0.5 { let o = c.contentOffset; c.contentSize = size; c.contentOffset = o }
        guard session.content.layout != .infinite else { c.contentInset = .zero; return }
        // Quando la tela è ruotata il rotore sporge: il margine in più lascia raggiungere ogni bordo.
        let w = rotor.bounds.width, h = rotor.bounds.height, ex = (w - bounds.width) / 2, ey = (h - bounds.height) / 2
        let side = max((w - size.width) / 2, 8 + ex)
        let i = UIEdgeInsets(top: max(safeAreaInsets.top + 8 + ey, 0), left: side, bottom: max(safeAreaInsets.bottom + 120 + ey, 0), right: side)
        if c.contentInset != i { let o = c.contentOffset; c.contentInset = i; c.contentOffset = o }
    }
    /// Mette `p` al centro a questo zoom.
    func place(_ p: CGPoint, _ z: CGFloat) {
        let z = min(max(z, Self.zooms.lowerBound), Self.zooms.upperBound), c = canvas
        following = true
        if c.zoomScale != z { c.zoomScale = z }
        resize()
        c.contentOffset = CGPoint(x: p.x * z - rotor.bounds.width / 2, y: p.y * z - rotor.bounds.height / 2)
        following = false
        follow()
    }
    func set(rotation r: CGFloat) { let c = middle; rotation = atan2(sin(r), cos(r)); layoutRotor(); place(c, zoom) }

    func go(to p: CGPoint, zoom z: CGFloat, rotation r: CGFloat? = nil, animated: Bool) {
        stopFlight()
        let c0 = middle, z0 = zoom, r0 = rotation, r1 = r ?? rotation
        guard animated, !UIAccessibility.isReduceMotionEnabled, window != nil else { rotation = r1; layoutRotor(); place(p, z); settle(); return }
        var start: CFTimeInterval?
        fly = { [weak self] now in
            guard let self else { return false }
            if start == nil { start = now }
            let t = min(1, (now - start!) / 0.38), k = CGFloat(1 - pow(1 - t, 3))
            let zoom = z0 * pow(z / z0, k)
            if r0 != r1 { self.rotation = t == 1 ? r1 : r0 + (r1 - r0) * k; self.layoutRotor() }
            self.place(CGPoint(x: c0.x + (p.x - c0.x) * k, y: c0.y + (p.y - c0.y) * k), zoom)
            if t == 1 { self.settle() }
            return t < 1
        }
        let l = CADisplayLink(target: self, selector: #selector(frame(_:))); l.add(to: .main, forMode: .common); flight = l
    }
    @objc private func frame(_ l: CADisplayLink) { if fly?(l.timestamp) != true { stopFlight() } }
    private func stopFlight() { flight?.invalidate(); flight = nil; fly = nil }
    override func willMove(toWindow w: UIWindow?) { super.willMove(toWindow: w); if w == nil { stopFlight() } }

    // MARK: inseguimento
    private func reset(_ r: Row) {
        let c = r.canvas
        c.transform = .identity
        if c.zoomScale != zoom { c.zoomScale = zoom }
        // La tela può fermarsi al suo limite: il resto lo fa la trasformazione.
        let z = c.zoomScale; r.base = (z, z == zoom ? offset : offset * (z / zoom))
        c.contentOffset = r.base.o
        if z != zoom { align(r) }
    }
    private func align(_ r: Row) {
        let k = zoom / r.base.z, o = r.base.o, w = rotor.bounds.width / 2, h = rotor.bounds.height / 2
        r.canvas.transform = CGAffineTransform(a: k, b: 0, c: 0, d: k, tx: o.x * k - offset.x + w * (k - 1), ty: o.y * k - offset.y + h * (k - 1))
    }
    /// Allinea tutto alla tela attiva. Zoomare una tela costa: per fotogramma ne aggiorna una, le altre seguono con una trasformazione.
    private func follow() {
        guard placed else { return }
        let a = canvas
        zoom = a.zoomScale; offset = a.contentOffset
        let others = layerIDs.filter { $0 != active }.compactMap { rows[$0] }.filter { !$0.canvas.isHidden }
        turn = others.isEmpty ? 0 : (turn + 1) % others.count
        for (i, r) in others.enumerated() { if r.base.z == zoom || i == turn { reset(r) } else { align(r) } }
        let t = contentTransform
        for r in rows.values { r.objects.transform = t }
        tapes.transform = t; guides.transform = t; paper.follow(t)
        chrome.follow(t, rotation: rotation)
        let seen = rotor.bounds.applying(t.inverted())
        if prepared.isNull || !prepared.contains(seen) || abs(log2(zoom / preparedZoom)) > 0.9 { prepare(seen) }
        controller?.viewportMoved()
    }
    /// Prepara carta e oggetti in un'area più grande di quella visibile.
    private func prepare(_ seen: CGRect) {
        prepared = seen.insetBy(dx: -seen.width / 2, dy: -seen.height / 2); preparedZoom = zoom
        let c = session.content, shown = MapLayout.visible(c.objects, all: c.objects), dark = traitCollection.userInterfaceStyle == .dark
        let lifted = chrome.lifted
        paper.prepare(prepared, zoom: zoom)
        for l in c.layers where !l.hidden {
            rows[l.id]?.objects.controller = controller
            rows[l.id]?.objects.show(shown.filter { $0.layer == l.id && !$0.isTape && !lifted.contains($0.id) }, edges: MapLayout.edges(c.objects, layer: l.id, without: lifted), in: prepared, zoom: zoom, dark: dark)
        }
        let visible = Set(c.layers.filter { !$0.hidden }.map(\.id))
        tapes.controller = controller
        tapes.show(shown.filter { $0.isTape && visible.contains($0.layer) && !lifted.contains($0.id) }, edges: nil, in: prepared, zoom: zoom, dark: dark)
    }
    func refreshObjects() { prepare(rotor.bounds.applying(contentTransform.inverted())) }
    /// Fine di un movimento: tutte le tele tornano nitide e la posizione si salva.
    private func settle() {
        for (id, r) in rows where id != active { reset(r) }
        refreshObjects(); resize()
        session.viewport = Viewport(center: middle, zoom: zoom, rotation: rotation)
    }

    /// Ferma il foglio dov'è: chi comincia a scrivere non deve vederselo scappare sotto la penna.
    func halt() {
        let c = canvas, pan = c.panGestureRecognizer
        guard c.isDragging || c.isDecelerating else { return }
        if c.isDragging, pan.isEnabled { pan.isEnabled = false; pan.isEnabled = true }
        c.setContentOffset(c.contentOffset, animated: false)
        settle()
    }

    // MARK: tela attiva
    func scrollViewDidScroll(_ s: UIScrollView) { if !following { follow() } }
    func scrollViewDidZoom(_ s: UIScrollView) { if !following { resize(); follow() } }
    func scrollViewWillBeginDragging(_ s: UIScrollView) { stopFlight() }
    func scrollViewDidEndZooming(_ s: UIScrollView, with v: UIView?, atScale z: CGFloat) { settle() }
    func scrollViewDidEndDragging(_ s: UIScrollView, willDecelerate d: Bool) { if !d { settle() } }
    func scrollViewDidEndDecelerating(_ s: UIScrollView) { settle() }

    static func isDot(_ s: PKStroke, zoom: Double) -> Bool {
        let p = s.path.map { $0.location.applying(s.transform) }
        return p.allSatisfy { $0.distance(p[0]) * zoom < 6 }
    }
    func canvasViewDidBeginUsingTool(_ c: PKCanvasView) { rows[active]?.used = true; rows[active]?.fresh = true; controller?.beganInk() }
    func canvasViewDrawingDidChange(_ c: PKCanvasView) {
        // Caricare un disegno passa di qui: conta solo ciò che ha fatto uno strumento.
        guard let r = rows[active], c === r.canvas, r.used else { return }
        if r.fresh, controller?.dismissing == true, c.drawing.strokes.count == r.strokes + 1, let s = c.drawing.strokes.last, Self.isDot(s, zoom: zoom) {
            r.used = false; reload(force: true); return
        }
        commit(c.drawing, first: r.fresh || c.drawing.strokes.count > r.strokes)
        r.fresh = false
    }
    /// Aggiunge un tratto fatto da noi. PencilKit lo disegna un fotogramma dopo: senza `cover` la linea lampeggerebbe.
    func add(_ s: PKStroke, cover: CALayer) {
        guard let r = rows[active] else { return }
        guides.layer.addSublayer(cover); waiting.append((s, cover))
        if r.strokes < large { catchUp() } else if merging == nil { mergeNext() }
    }
    /// Tratti finiti, già visibili grazie alla copertura, che devono ancora entrare nel disegno.
    private var waiting: [(stroke: PKStroke, cover: CALayer)] = []
    private var merging: Task<Void, Never>?
    /// Da quanti tratti in su unirne uno al disegno costa più di un fotogramma, e va fatto fuori dal filo principale.
    var large = 10_000
    /// Li fa entrare subito: serve prima di tutto ciò che legge o cambia la nota.
    func catchUp() {
        merging?.cancel(); merging = nil
        let w = waiting; waiting = []
        for x in w { if let r = rows[active] { enter(x, r, r.canvas.drawing.appending(PKDrawing(strokes: [x.stroke]))) } }
    }
    private func mergeNext() {
        guard let w = waiting.first, let r = rows[active] else { merging = nil; return }
        let base = r.canvas.drawing, id = active, rev = session.state.revision[id]
        merging = Task {
            let d = await Task.detached(priority: .userInitiated) { base.appending(PKDrawing(strokes: [w.stroke])) }.value
            guard !Task.isCancelled else { return }
            guard active == id, session.state.revision[id] == rev else { catchUp(); return }
            waiting.removeFirst(); enter(w, r, d); mergeNext()
        }
    }
    private func enter(_ w: (stroke: PKStroke, cover: CALayer), _ r: Row, _ d: PKDrawing) {
        covers.append(w.cover); uncover([w.cover], after: 1)
        r.used = false; r.canvas.drawing = d; commit(d, first: true)
    }
    private(set) var covers: [CALayer] = []
    private func uncover(_ v: [CALayer], after s: Double) {
        Task { try? await Task.sleep(for: .seconds(s)); v.forEach { $0.removeFromSuperlayer() }; covers.removeAll { v.contains($0) } }
    }
    private func uncover() { covers.forEach { $0.removeFromSuperlayer() }; covers = [] }
    /// Può riferirsi al disegno di prima, quindi la copertura resta ancora un attimo.
    func canvasViewDidFinishRendering(_ c: PKCanvasView) { if !covers.isEmpty { uncover(covers, after: 0.1) } }
    func commit(_ drawing: PKDrawing, first: Bool) {
        guard let r = rows[active] else { return }
        var d = drawing
        let c = session.content, hidden = MapLayout.hidden(c.objects)
        if !hidden.isEmpty {
            // I nodi chiusi non sono sulla tela: i loro tratti vanno rimessi.
            let shown = Set(MapLayout.visibleInk(session.state[active], c.objects).strokes.map(\.id))
            d = PKDrawing(strokes: d.strokes + session.state[active].strokes.filter { !shown.contains($0.id) })
        }
        r.strokes = drawing.strokes.count
        session.ink(active, d, first: first)
        r.shown = (session.state.revision[active] ?? -1) &+ (hidden.isEmpty ? 0 : hidden.hashValue)
        if session.content.layout == .vertical { let p = PageLayout.rects(session.state); if p != pageRects { pageRects = p; paper.set(session.content, rects: p, session: session, dark: traitCollection.userInterfaceStyle == .dark); resize(); prepared = .null; follow() } }
        controller?.inked()
    }
    /// Sostituisce il disegno attivo da codice, come un solo gesto.
    func replaceInk(_ d: PKDrawing) {
        guard let r = rows[active] else { return }
        r.used = false; r.canvas.load(d)
        commit(d, first: true)
    }
    /// Annulla il tratto in corso senza lasciarlo sulla tela.
    func cancelStroke() {
        let g = canvas.drawingGestureRecognizer
        rows[active]?.used = false
        for g in [g, gestures.tool] where g.isEnabled { g.isEnabled = false; g.isEnabled = true }
    }
    /// Mostra solo una parte dei tratti mentre si sposta una selezione.
    func hideStrokes(_ ids: Set<UUID>) {
        uncover()
        for r in rows.values where !ids.isEmpty {
            let all = r.canvas.drawing.strokes, keep = all.filter { !ids.contains($0.id) }
            if keep.count != all.count { r.used = false; r.canvas.drawing = PKDrawing(strokes: keep); r.shown = -1 }
        }
    }

    // MARK: rotazione
    private var grip: (point: CGPoint, spread: CGFloat, zoom: CGFloat, angle: CGFloat, rotation: CGFloat)?
    @objc private func spin(_ g: UIRotationGestureRecognizer) {
        switch g.state {
        case .changed where g.numberOfTouches == 2:
            let a = g.location(ofTouch: 0, in: self), b = g.location(ofTouch: 1, in: self), m = (a + b) * 0.5, spread = max(a.distance(b), 1)
            if grip == nil {
                // Fino a 12° è uno zoom storto, non una rotazione.
                guard abs(g.rotation) > .pi / 15 else { return }
                let c = canvas
                c.pinchGestureRecognizer?.isEnabled = false; c.panGestureRecognizer.isEnabled = false
                grip = (toContent(m), spread, zoom, g.rotation, rotation)
            }
            guard let s = grip else { return }
            var r = s.rotation + g.rotation - s.angle
            r = atan2(sin(r), cos(r))
            if abs(r) < .pi / 36 { r = 0 }
            if r == 0, rotation != 0 { UISelectionFeedbackGenerator().selectionChanged() }
            rotation = r; layoutRotor()
            let z = min(max(s.zoom * spread / s.spread, Self.zooms.lowerBound), Self.zooms.upperBound)
            // Il punto della nota preso tra le dita resta tra le dita.
            let q = rotor.convert(m, from: self), h = rotor.bounds.mid
            place(CGPoint(x: s.point.x - (q.x - h.x) / z, y: s.point.y - (q.y - h.y) / z), z)
        case .ended, .cancelled, .failed:
            guard grip != nil else { return }
            grip = nil
            canvas.pinchGestureRecognizer?.isEnabled = true; canvas.panGestureRecognizer.isEnabled = true
            settle(); controller?.rotated()
        default: break
        }
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
}
extension NoteContent {
    /// La carta colorata e i PDF non seguono il tema del telefono.
    var style: UIUserInterfaceStyle { PaperRenderer.isDark(paper) ? .dark : paper.color != nil || pages.contains { $0.pdfPage != nil } ? .light : .unspecified }
}
