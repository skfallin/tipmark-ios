import UIKit
import PencilKit
import Observation

enum CanvasSheet: Identifiable, Equatable {
    case ask(whole: Bool), send, pin(UUID), pins, layers, paper, pages, export, versions, table(UUID), latex(UUID?), link(UUID?), camera, video(UUID), transcript(UUID), cards(String?), font, handText, tidy, penHelp, answer(String, why: String)
    var id: String { "\(self)" }
}

/// Collega gesti, palette e pannelli alla nota aperta.
@MainActor @Observable final class CanvasController: NSObject {
    let session: NoteSession
    @ObservationIgnored let stage: LayerStage
    @ObservationIgnored let palette = ToolPalette()
    private(set) var mode = CanvasMode.ink
    private(set) var selection = Selection()
    private(set) var isRotated = false
    var sheet: CanvasSheet? { didSet { if sheet != nil { endEditing() } } }
    /// Il tocco in corso è servito a chiudere una selezione o un testo: se resta un punto non è scrittura.
    @ObservationIgnored private(set) var dismissing = false
    var finder: Finder?
    var recorder: AudioRecorder?
    /// Microfono in accensione.
    var starting: UUID?
    var playback: AudioPlayback?
    var transcribing: Set<UUID> = []
    /// Elementi da attaccare al prossimo che si tocca.
    var linking: Selection?
    @ObservationIgnored var typing: Task<Void, Never>?
    @ObservationIgnored var exporting = ExportTarget.note
    /// Quanto la linea viene resa ferma, da 0 (niente) a 1.
    var penHelp: Double { didSet { UserDefaults.standard.set(penHelp, forKey: "penHelp") } }
    /// Con l'aiuto acceso la linea la disegniamo noi: PencilKit non lascia cambiare il tratto mentre nasce.
    var steadies: Bool { penHelp > 0 && mode == .ink && !stage.canvas.isRulerActive && session.canDraw(on: stage.active) && (palette.tool as? PKInkingTool).map { PenGuide.inks.contains($0.inkType) } == true }
    /// In mano c'è la gomma che toglie il tratto intero: il cerchio lo disegniamo noi, a quella a pixel lo mette già PencilKit.
    var erasesObjects: Bool { mode == .ink && (palette.tool as? PKEraserTool)?.eraserType == .vector && session.canDraw(on: stage.active) }
    /// L'AI sta rispondendo alla selezione.
    var thinking: Thinking?
    /// Il servizio che aspetta il permesso per rispondere alla selezione.
    var consent: AITarget?
    var fingerDraws: Bool { didSet { UserDefaults.standard.set(fingerDraws, forKey: "fingerDraws"); stage.refreshTools() } }
    /// Spenta: niente tavolozza, non si scrive e la penna scorre il foglio come un dito.
    var penOn: Bool { didSet { UserDefaults.standard.set(!penOn, forKey: "penOff"); if !penOn { use(.ink) }; stage.refreshTools(); appeared() } }
    var fingerWrites: Bool { penOn && fingerDraws }
    /// Cornice che si sta sistemando.
    var frame: ExportFrame? { didSet { stage.chrome.frameBox = frame.map { Box(rect: $0.rect, turn: false) } } }

    private enum Drag { case box(Grip), frame(Grip), lasso, tape, laser, compassCenter, compassRadius, compassArc, ink }
    @ObservationIgnored private var pending: Drag?
    @ObservationIgnored private var from = CGPoint.zero
    @ObservationIgnored private var original = CGRect.zero
    @ObservationIgnored private var move = CGAffineTransform.identity
    @ObservationIgnored private var carried = Selection()
    @ObservationIgnored private var resized: CGSize?
    @ObservationIgnored private var ghost: UIView?
    @ObservationIgnored private let sketch = CAShapeLayer()
    @ObservationIgnored private let beam = CAShapeLayer.laser()
    @ObservationIgnored private let laser = Laser()
    @ObservationIgnored private var lit = 0
    @ObservationIgnored private var sweep: CGFloat = 0
    @ObservationIgnored private var inkStart = Date.now
    @ObservationIgnored private var baseline: PKDrawing?
    @ObservationIgnored private var menu: UIEditMenuInteraction!
    @ObservationIgnored var editor: TextEditorOverlay?
    /// Stile della casella aperta; nil = nessuna.
    var editingText: TextStyle?
    /// Nodo di mappa di cui si sta scrivendo il testo.
    var editedNode: UUID?
    /// Voci aggiunte al menu della selezione dalle funzioni che arrivano dopo.
    var extraActions: [UIMenuElement] {
        var map: [UIMenuElement] = mapMenu.map { [$0] } ?? []
        map.append(UIAction(title: String(localized: "Copia come testo"), image: UIImage(systemName: "text.viewfinder")) { [weak self] _ in Task { await self?.copyText() } })
        map.append(UIAction(title: String(localized: "Rispondi"), image: UIImage(systemName: "sparkles")) { [weak self] _ in self?.answerSelection() })
        map.append(UIAction(title: String(localized: "Chiedi altro all'AI"), image: UIImage(systemName: "text.bubble")) { [weak self] _ in self?.sheet = .ask(whole: false) })
        if !session.readOnly { map.append(UIAction(title: String(localized: "Crea flashcard"), image: UIImage(systemName: "rectangle.on.rectangle.angled")) { [weak self] _ in self?.cardFromSelection() }) }
        if !session.readOnly, !selection.strokes.isEmpty { map.append(UIAction(title: String(localized: "Sistema la scrittura"), image: UIImage(systemName: "wand.and.sparkles")) { [weak self] _ in self?.sheet = .tidy }) }
        guard recorder == nil, let (id, t) = selectedMoment else { return map }
        return map + [UIAction(title: String(localized: "Riascolta"), image: UIImage(systemName: "waveform")) { [weak self] _ in self?.play(id, at: t) }]
    }

    init(session: NoteSession) {
        self.session = session; stage = LayerStage(session: session)
        fingerDraws = UserDefaults.standard.bool(forKey: "fingerDraws"); penOn = !UserDefaults.standard.bool(forKey: "penOff"); penHelp = UserDefaults.standard.double(forKey: "penHelp")
        super.init()
        stage.controller = self
        session.onChange = { [weak self] in self?.changed() }
        session.catchUp = { [weak self] in self?.stage.catchUp() }
        palette.changed = { [weak self] in self?.toolChanged() }
        sketch.fillColor = nil; sketch.lineCap = .round; sketch.lineJoin = .round; stage.guides.layer.addSublayer(sketch)
        stage.guides.layer.addSublayer(beam)
        laser.drawn = { [weak self] p in guard let self else { return }; beam.showLaser(p, zoom: stage.zoom); Presentation.shared.laser(p) }
        menu = UIEditMenuInteraction(delegate: self); stage.addInteraction(menu)
        mode = palette.mode; changed(reload: false); applyTool()
    }
    func appeared() { showTools(finder == nil && mode != .frame && sheet == nil); isRotated = stage.rotation != 0 }
    func showTools(_ on: Bool) { palette.picker.setVisible(on && penOn, forFirstResponder: stage); if on { stage.becomeFirstResponder() } }

    // MARK: stato
    private func changed(reload: Bool = true) {
        let s = session.state
        // Un annulla può togliere ciò che era scelto.
        if !selection.isEmpty {
            let o = Set(s.content.objects.map(\.id)), k = s.content.layers.reduce(into: Set<UUID>()) { r, l in if !selection.strokes.isEmpty { r.formUnion(s[l.id].strokes.map(\.id)) } }
            selection.objects.formIntersection(o); selection.strokes.formIntersection(k)
        }
        if let p = playback, object(p.id) == nil { stopPlayback() }
        if reload { stage.reload() }
        stage.chrome.pins = s.content.pins
        stage.chrome.knobs = MapLayout.knobs(s.content)
        refreshBox(); present()
    }
    private func refreshBox() {
        let s = session.state
        guard let r = selection.bounds(in: s) else { stage.chrome.box = nil; return }
        if let o = single { stage.chrome.box = Box(rect: o.frame, angle: o.rotation, right: o.rotation == 0 && o.stretchesWide, bottom: o.rotation == 0 && o.stretchesTall) }
        else { stage.chrome.box = Box(rect: r.insetBy(dx: -6, dy: -6)) }
    }
    /// L'unico oggetto scelto, se non ci sono anche tratti.
    var single: CanvasObject? { selection.strokes.isEmpty && selection.objects.count == 1 ? session.content.objects.first { $0.id == selection.objects.first } : nil }
    func select(_ s: Selection, menu show: Bool = false) {
        selection = s; refreshBox()
        if show { showMenu() } else { menu?.dismissMenu() }
    }

    // MARK: strumenti
    private func toolChanged() {
        stopFrame()
        let m = palette.mode
        if m != mode { mode = m; if m != .lasso { select(Selection()) } }
        stage.chrome.compass = m == .compass ? stage.chrome.compass ?? CompassTool(center: stage.middle, radius: 110 / stage.zoom) : nil
        applyTool()
    }
    func applyTool() {
        stage.catchUp()
        if let t = palette.tool, mode == .ink { stage.canvas.tool = t }
        stage.canvas.isRulerActive = palette.picker.isRulerActive
        stage.refreshTools()
    }
    func use(_ m: CanvasMode) { palette.select(m) }
    func use(_ p: FavoritePen) { if let t = p.tool { if !penOn { penOn = true }; palette.picker.selectedTool = t } }
    var pen: PKInkingTool {
        (palette.tool as? PKInkingTool) ?? (stage.canvas.tool as? PKInkingTool) ?? PKInkingTool(.pen, color: .label)
    }
    func edit(frame f: ExportFrame) { select(Selection()); mode = .frame; frame = f; stage.refreshTools(); showTools(false) }
    func stopFrame() { guard frame != nil || mode == .frame else { return }; frame = nil; mode = palette.mode; applyTool(); showTools(true) }

    // MARK: avvisi dal palco
    func viewportMoved() { editor?.follow(); present() }
    /// Aggiorna lo schermo esterno, se questa è la nota che mostra.
    private func present() { if Presentation.shared.canvas === self { Presentation.shared.changed() } }
    func rotated() { isRotated = stage.rotation != 0 }
    func straighten() { stage.go(to: stage.middle, zoom: stage.zoom, rotation: 0, animated: true); isRotated = false }
    func beganInk() { dismissing = !selection.isEmpty || editor != nil; endEditing(); baseline = session.state[stage.active]; if !selection.isEmpty { select(Selection()) } }
    func inked() { let k = MapLayout.knobs(session.content); if k != stage.chrome.knobs { stage.chrome.knobs = k; stage.refreshObjects() }; present() }

    /// Penna ferma a fine tratto: la forma prende il posto del tratto in corso.
    func perfect(_ pts: [CGPoint]) {
        guard mode == .ink, palette.tool is PKInkingTool, !stage.canvas.isRulerActive, session.canDraw(on: stage.active),
              ShapeFitter.length(pts) * stage.zoom > 40, let f = ShapeFitter.fit(pts) else { return }
        stage.catchUp()
        // Con l'aiuto il tratto in corso non è ancora nella nota.
        guard let base = steadies ? session.state[stage.active] : baseline else { return }
        stage.cancelStroke(); dragEnded([], cancelled: true)
        addStroke(f.points, to: base)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    private func addStroke(_ pts: [CGPoint], to base: PKDrawing) {
        let t = pen
        stage.replaceInk(base.appending(PKDrawing(strokes: [InkPen.stroke(pts, ink: t.ink, size: InkPen.size(t))])))
    }

    // MARK: trascinamenti
    /// Dice se questo tocco è per un attrezzo, invece che per la tela.
    func claims(_ p: CGPoint, pen: Bool) -> Bool {
        pending = operation(p, pen: pen); return pending != nil
    }
    private func operation(_ p: CGPoint, pen: Bool) -> Drag? {
        let c = stage.chrome, draws = pen || fingerWrites
        if mode == .laser, draws { return .laser }
        guard !session.readOnly else { return nil }
        if let b = c.frameBox { return c.grip(at: p, of: b).map { .frame($0) } }
        if let b = c.box, !(mode == .ink && pen), let g = c.grip(at: p, of: b) { return .box(g) }
        switch mode {
        case .ink: return draws && steadies ? .ink : nil
        case .frame: return nil
        case .lasso: return draws ? .lasso : nil
        case .laser: return nil
        case .tape: return draws ? .tape : nil
        case .compass:
            guard let k = c.compass else { return nil }
            let q = p.applying(stage.contentTransform.inverted()), reach = 24 / stage.zoom
            if q.distance(CGPoint(x: k.center.x + k.radius, y: k.center.y)) < reach { return .compassRadius }
            if q.distance(k.center) < reach { return .compassCenter }
            return draws ? .compassArc : nil
        }
    }
    func dragBegan(at p: CGPoint) {
        guard let d = pending else { return }
        if case .ink = d {} else { stage.catchUp() }
        from = p; move = .identity; resized = nil; menu.dismissMenu()
        switch d {
        case .box(let g):
            original = stage.chrome.box?.rect ?? .zero
            // Un nodo si porta dietro il suo ramo.
            carried = selection
            if g == .body { carried.objects = MapLayout.branch(selection.objects, session.content.objects); carried = carried.completed(in: session.state) }
            lift()
        case .frame: original = frame?.rect ?? .zero
        case .compassCenter: original.origin = stage.chrome.compass?.center ?? p
        case .compassArc: sweep = 0
        case .lasso: select(Selection())
        case .laser: lit = 0
        case .ink: beganInk(); inkStart = .now
        default: break
        }
    }
    func dragMoved(_ pts: [CGPoint]) {
        guard let d = pending, let p = pts.last else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        switch d {
        case .box(let g): dragBox(g, p)
        case .frame(let g): if var f = frame { f.rect = Self.resize(original, g, by: p - from, ratio: f.ratio); frame = f }
        case .lasso: draw(pts, close: true, color: stage.tintColor, width: 1.5, dash: [5, 4])
        case .laser: laser.add(Array(pts.dropFirst(lit)), first: lit == 0); lit = pts.count
        case .tape:
            let e = Self.straight(from, p)
            draw([from, e], color: (palette.custom?.color ?? .systemYellow).withAlphaComponent(0.7), width: tapeWidth * stage.zoom)
        case .ink:
            let t = pen, dark = stage.traitCollection.userInterfaceStyle == .dark
            // La matita ha la grana, qui no: un po' trasparente le somiglia di più.
            let color = PKInkingTool.convertColor(t.color, from: .light, to: dark ? .dark : .light).withAlphaComponent(t.color.cgColor.alpha * (t.inkType == .pencil ? 0.7 : 1))
            draw(PenGuide.pull(pts, level: penHelp, zoom: stage.zoom, lift: false), round: true, color: color, width: InkPen.seen(t) * stage.zoom)
        case .compassCenter: stage.chrome.compass?.center = original.origin + (p - from)
        case .compassRadius: if let c = stage.chrome.compass { stage.chrome.compass?.radius = max(c.center.distance(p), 6) }
        case .compassArc: if let c = stage.chrome.compass { sweep = Self.sweep(pts, around: c.center); draw(Self.arc(c, from: pts[0], sweep: sweep), color: pen.color, width: pen.width * stage.zoom) }
        }
    }
    func dragEnded(_ pts: [CGPoint], cancelled: Bool) {
        guard let d = pending else { return }
        if case .laser = d { pending = nil; laser.lift(); return }
        if case .ink = d, !cancelled, !pts.isEmpty { dragMoved(pts); finishInk(pts) }
        pending = nil; sketch.path = nil
        if case .box = d { drop(cancelled: cancelled); return }
        guard !cancelled, let p = pts.last else { return }
        switch d {
        case .lasso:
            let path = CGMutablePath(); path.addLines(between: pts); path.closeSubpath()
            select(.inside(path, layer: stage.active, in: session.state), menu: true)
        case .tape:
            let e = Self.straight(from, p), n = from.distance(e)
            guard n > 8 else { return }
            let o = CanvasObject(layer: session.content.activeLayer, frame: CGRect(center: (from + e) * 0.5, size: CGSize(width: n, height: tapeWidth)), rotation: atan2(e.y - from.y, e.x - from.x),
                                 kind: .tape(color: (palette.custom?.color ?? .systemYellow).hex, revealed: false))
            session.edit(String(localized: "Nastro")) { $0.content.objects.append(o) }
        case .compassArc:
            guard let c = stage.chrome.compass, abs(sweep) > 0.02, session.canDraw(on: stage.active) else { return }
            addStroke(Self.arc(c, from: pts[0], sweep: sweep), to: session.state[stage.active])
        case .frame: saveFrame()
        default: break
        }
    }
    /// La linea disegnata da noi diventa un tratto vero e resta sopra la tela finché PencilKit non lo ha disegnato.
    private func finishInk(_ pts: [CGPoint]) {
        let dot = pts.allSatisfy { $0.distance(pts[0]) * stage.zoom < 6 }
        if dot, dismissing { return }
        var line = dot && pts.count == 1 ? [pts[0], pts[0]] : PenGuide.pull(pts, level: penHelp, zoom: stage.zoom, lift: true)
        if line.count == 2 { line.insert((line[0] + line[1]) * 0.5, at: 1) }
        let path = CGMutablePath(); path.addLines(between: line)
        let cover = CAShapeLayer(); cover.fillColor = nil; cover.lineCap = .round; cover.lineJoin = .round
        cover.path = path; cover.strokeColor = sketch.strokeColor; cover.lineWidth = sketch.lineWidth
        // shortcut: spessore costante, la pressione non conta; da aggiungere se si usa una Pencil che la sente.
        stage.add(InkPen.stroke(line, ink: pen.ink, size: InkPen.size(pen), date: inkStart), cover: cover)
    }
    private var tapeWidth: CGFloat { (palette.custom?.width).map { $0 > 0 ? $0 : 32 } ?? 32 }
    private func saveFrame() {
        guard let f = frame, session.content.frames.contains(where: { $0.id == f.id }) else { return }
        session.quiet { c in if let i = c.frames.firstIndex(where: { $0.id == f.id }) { c.frames[i] = f } }
    }
    private func draw(_ pts: [CGPoint], close: Bool = false, round: Bool = false, color: UIColor, width: CGFloat, dash: [NSNumber]? = nil) {
        let k = 1 / stage.zoom, path = CGMutablePath(); path.addLines(between: pts); if close { path.closeSubpath() }
        sketch.path = path; sketch.strokeColor = color.resolvedColor(with: stage.traitCollection).cgColor
        sketch.lineWidth = width * k; sketch.lineDashPattern = dash?.map { NSNumber(value: $0.doubleValue * k) }
        sketch.lineCap = close || round ? .round : .butt
    }

    // MARK: spostare la selezione
    private func dragBox(_ g: Grip, _ p: CGPoint) {
        guard let b = stage.chrome.box else { return }
        let m = original.mid, d = p - from
        switch g {
        case .body: move = CGAffineTransform(translationX: d.x, y: d.y)
        case .corner(let i):
            let q = b.corners, a = q[(i + 2) % 4], v = q[i] - a, n = max(v.x * v.x + v.y * v.y, 0.01), w = q[i] + d - a
            let k = max((w.x * v.x + w.y * v.y) / n, 0.05)
            move = CGAffineTransform(translationX: a.x, y: a.y).scaledBy(x: k, y: k).translatedBy(x: -a.x, y: -a.y)
        case .turn:
            var r = atan2(p.y - m.y, p.x - m.x) - atan2(from.y - m.y, from.x - m.x)
            let quarter = ((b.angle + r) / (.pi / 2)).rounded() * .pi / 2
            if abs(b.angle + r - quarter) < 0.07 { r = quarter - b.angle }
            move = CGAffineTransform(translationX: m.x, y: m.y).rotated(by: r).translatedBy(x: -m.x, y: -m.y)
        case .right, .bottom:
            let s = CGSize(width: max(original.width + (g == .right ? d.x : 0), 24), height: max(original.height + (g == .bottom ? d.y : 0), 16))
            resized = s; stage.chrome.box?.rect.size = s; return
        }
        stage.chrome.live = move
        // La copia sollevata gira attorno al proprio centro.
        if let ghost { ghost.center = ghostCenter.applying(move); ghost.transform = CGAffineTransform(a: move.a, b: move.b, c: move.c, d: move.d, tx: 0, ty: 0) }
    }
    @ObservationIgnored private var ghostCenter = CGPoint.zero
    /// Stacca la selezione dalla tela e la mostra come un'unica immagine, così trascinarla non ricalcola nulla.
    private func lift() {
        guard let r = carried.bounds(in: session.state)?.insetBy(dx: -4, dy: -4) else { return }
        let scale = min(stage.traitCollection.displayScale * max(stage.zoom, 0.1), 3000 / max(r.width, r.height))
        let im = picture(of: carried, rect: r, scale: scale, dark: stage.traitCollection.userInterfaceStyle == .dark)
        let v = UIImageView(image: im); v.frame = r; ghostCenter = r.mid; ghost = v
        stage.guides.addSubview(v)
        stage.chrome.lifted = carried.objects; stage.hideStrokes(carried.strokes); stage.refreshObjects()
    }
    private func drop(cancelled: Bool) {
        ghost?.removeFromSuperview(); ghost = nil
        stage.chrome.lifted = []; stage.chrome.live = .identity
        let sel = selection, all = carried, t = move, size = resized
        if cancelled || t.isIdentity && size == nil { stage.reload(); refreshBox(); return }
        session.edit(size == nil ? String(localized: "Sposta") : String(localized: "Ridimensiona")) { s in
            if let size { if let i = s.content.objects.firstIndex(where: { sel.objects.contains($0.id) }) { s.content.objects[i].frame.size = size; s.content.objects[i].fitHeight() } }
            else { all.apply(t, to: &s) }
        }
        stage.reload(); refreshBox()
    }

    // MARK: tocchi
    func tapped(_ p: CGPoint, at r: CGPoint) {
        if editor != nil { endEditing(); return }
        if mode == .frame { return }
        if linking != nil { finishLinking(at: p); return }
        if let pin = stage.chrome.pin(at: r) { sheet = .pin(pin.id); return }
        if let k = stage.chrome.knob(at: r) { if !session.readOnly { toggleBranch(k) }; return }
        if replay(at: p) { return }
        let c = session.content
        if let o = hit(p) {
            if o.isTape, mode != .lasso { flip(o); return }
            let again = single?.id == o.id
            if mode != .lasso, case .audio = o.kind { if playback?.id != o.id { play(o.id) }; pick(o.id, menu: true); return }
            guard c.layers.first(where: { $0.id == o.layer })?.locked != true else { return }
            if again { if !open(o) { showMenu() } } else { select(Selection(objects: [o.id]).completed(in: session.state), menu: true) }
        } else if let b = stage.chrome.box, stage.chrome.grip(at: r, of: b) == .body { showMenu() } else { select(Selection()) }
        // Se il tocco ha aperto un testo, la tastiera resta sua.
        if editor == nil { stage.becomeFirstResponder() }
    }
    /// L'oggetto più in alto sotto il punto.
    func hit(_ p: CGPoint) -> CanvasObject? {
        let c = session.content, shown = MapLayout.visible(c.objects, all: c.objects).filter { $0.contains(p) }
        if let t = shown.last(where: { o in o.isTape && c.layers.contains { $0.id == o.layer && !$0.hidden } }) { return t }
        for l in c.layers.reversed() where !l.hidden { if let o = shown.last(where: { $0.layer == l.id && !$0.isTape }) { return o } }
        return nil
    }
    /// Il tocco su un nastro lo scopre: il suo menu sta nella pressione prolungata, che altrove mette una puntina.
    func held(_ p: CGPoint) {
        if editor == nil, mode != .frame, let o = hit(p), o.isTape { pick(o.id, menu: true) } else { addPin(at: p) }
    }
    func addPin(at p: CGPoint) {
        guard editor == nil, mode != .frame, !session.readOnly else { return }
        let pin = Pin(name: "", color: Palette.colors[0].hex, point: p, zoom: stage.zoom)
        session.edit(String(localized: "Puntina")) { $0.content.pins.append(pin) }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        sheet = .pin(pin.id)
    }
    func go(to pin: Pin) { stage.go(to: pin.point, zoom: pin.zoom, animated: true) }

    static let lockedLayer = String(localized: "Il livello attivo è bloccato o nascosto.")

    // MARK: azioni sulla selezione
    func deleteSelection() { let s = selection; guard !s.isEmpty else { return }; select(Selection()); session.edit(String(localized: "Elimina")) { s.delete(from: &$0) } }
    func duplicateSelection() { let s = selection; if let n = session.edit(String(localized: "Duplica"), { s.duplicate(in: &$0) }) { select(n) } }
    func moveSelection(to l: UUID) { let s = selection; session.edit(String(localized: "Cambia livello")) { s.move(to: l, in: &$0) }; refreshBox() }
    func restackSelection(front: Bool) { let s = selection; session.edit(String(localized: "Disponi")) { s.restack(front: front, in: &$0) } }

    /// Aggiunge un oggetto al centro di ciò che si vede e lo seleziona.
    @discardableResult
    func insert(_ kind: ObjectKind, size: CGSize, at p: CGPoint? = nil, name: String = String(localized: "Inserisci")) -> CanvasObject? {
        endEditing()
        let l = session.content.activeLayer
        guard session.state.isEditable(l) else { session.error = Self.lockedLayer; return nil }
        let o = CanvasObject(layer: l, frame: CGRect(center: p ?? stage.middle, size: size), kind: kind)
        session.edit(name) { $0.content.objects.append(o) }
        select(Selection(objects: [o.id]))
        return o
    }

    // MARK: geometria pura
    static func resize(_ r: CGRect, _ g: Grip, by d: CGPoint, ratio: Double?) -> CGRect {
        guard case .corner(let i) = g else { return g == .body ? r.offsetBy(dx: d.x, dy: d.y) : r }
        let left = i == 0 || i == 3, top = i < 2
        var w = max(r.width + (left ? -d.x : d.x), 24), h = max(r.height + (top ? -d.y : d.y), 24)
        if let k = ratio.map({ CGFloat($0) }) { if w / h > k { h = w / k } else { w = h * k } }
        return CGRect(x: left ? r.maxX - w : r.minX, y: top ? r.maxY - h : r.minY, width: w, height: h)
    }
    /// Quasi orizzontale o verticale diventa esatto.
    static func straight(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
        if abs(b.y - a.y) < abs(b.x - a.x) * 0.12 { return CGPoint(x: b.x, y: a.y) }
        if abs(b.x - a.x) < abs(b.y - a.y) * 0.12 { return CGPoint(x: a.x, y: b.y) }
        return b
    }
    static func sweep(_ pts: [CGPoint], around c: CGPoint) -> CGFloat {
        var s: CGFloat = 0
        for (a, b) in zip(pts, pts.dropFirst()) { let d = atan2(b.y - c.y, b.x - c.x) - atan2(a.y - c.y, a.x - c.x); s += atan2(sin(d), cos(d)) }
        return min(max(s, -2 * .pi), 2 * .pi)
    }
    static func arc(_ c: CompassTool, from p: CGPoint, sweep: CGFloat) -> [CGPoint] {
        let a = atan2(p.y - c.center.y, p.x - c.center.x), n = max(8, Int(abs(sweep) * 24))
        return (0...n).map { let t = a + sweep * CGFloat($0) / CGFloat(n); return CGPoint(x: c.center.x + cos(t) * c.radius, y: c.center.y + sin(t) * c.radius) }
    }
}

extension CanvasObject {
    var stretchesWide: Bool { switch kind { case .text: node == nil; case .table, .tape: true; default: false } }
    var stretchesTall: Bool { switch kind { case .table, .tape: true; default: false } }
    /// Quanto può allargarsi un nodo di testo prima di andare a capo.
    static func nodeWidth(_ s: TextStyle) -> CGFloat { s.size * 13 }
    /// Una casella di testo è alta quanto il suo testo; un nodo è anche largo quanto serve.
    mutating func fitHeight() { if case .text(let t, let s) = kind {
        if node != nil { let c = frame.mid, z = ObjectRenderer.textSize(t, s, width: Self.nodeWidth(s)); frame = CGRect(center: c, size: CGSize(width: max(z.width + 1, s.size * 2.5), height: z.height)); return }
        frame.size.height = ObjectRenderer.textSize(t, s, width: frame.width).height } }
}

// MARK: menu e scorciatoie
extension CanvasController: UIEditMenuInteractionDelegate {
    func showMenu() {
        guard let b = stage.chrome.box, stage.window != nil else { return }
        let r = stage.convert(stage.chrome.screenRect(of: b), from: stage.rotor)
        menu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: r.midX, y: max(r.minY, 80))))
    }
    func editMenuInteraction(_ i: UIEditMenuInteraction, targetRectFor c: UIEditMenuConfiguration) -> CGRect {
        guard let b = stage.chrome.box else { return .null }
        let r = stage.convert(stage.chrome.screenRect(of: b), from: stage.rotor).insetBy(dx: -8, dy: -36).intersection(stage.bounds.insetBy(dx: 8, dy: 100))
        return r.isNull ? CGRect(origin: c.sourcePoint, size: .zero) : r
    }
    func editMenuInteraction(_ i: UIEditMenuInteraction, menuFor c: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard !selection.isEmpty else { return nil }
        func act(_ t: String, _ s: String, _ a: UIMenuElement.Attributes = [], _ f: @escaping () -> Void) -> UIAction { UIAction(title: t, image: UIImage(systemName: s), attributes: a) { _ in f() } }
        var out: [UIMenuElement] = [
            // Per primo: sul Duo chiuso il resto finisce dietro la freccia.
            act(String(localized: "Elimina"), "trash", .destructive) { [weak self] in self?.deleteSelection() },
            act(String(localized: "Copia"), "doc.on.doc") { [weak self] in self?.copySelection() },
            act(String(localized: "Taglia"), "scissors") { [weak self] in self?.copySelection(); self?.deleteSelection() },
            act(String(localized: "Duplica"), "plus.square.on.square") { [weak self] in self?.duplicateSelection() },
        ]
        out += extraActions
        let layers = session.content.layers
        if layers.count > 1 {
            out.append(UIMenu(title: String(localized: "Livello"), image: UIImage(systemName: "square.3.layers.3d"), children: layers.reversed().map { l in
                let on = session.content.objects.contains { selection.objects.contains($0.id) && $0.layer == l.id } || !selection.pick(session.state).strokes[l.id, default: []].isEmpty
                return UIAction(title: l.name, attributes: l.locked ? .disabled : [], state: on ? .on : .off) { [weak self] _ in self?.moveSelection(to: l.id) }
            }))
        }
        if !selection.objects.isEmpty {
            out.append(UIMenu(title: String(localized: "Disponi"), image: UIImage(systemName: "square.2.stack.3d"), children: [
                act(String(localized: "Porta davanti"), "square.3.layers.3d.top.filled") { [weak self] in self?.restackSelection(front: true) },
                act(String(localized: "Porta dietro"), "square.3.layers.3d.bottom.filled") { [weak self] in self?.restackSelection(front: false) },
            ]))
        }
        return UIMenu(children: out)
    }
}
