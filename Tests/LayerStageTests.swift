import Testing
import UIKit
import PencilKit
@testable import Tipmark

@MainActor struct LayerStageTests {
    func stage() async throws -> (CanvasController, UIWindow) {
        let c = CanvasController(session: try await session()), w = UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
        c.stage.frame = w.bounds; w.addSubview(c.stage); w.isHidden = false; c.stage.layoutIfNeeded()
        return (c, w)
    }
    @Test func contentPointSurvivesZoomAndRotation() async throws {
        let (c, w) = try await stage(); defer { w.isHidden = true }
        for z in [0.1, 1, 5] { for r in [0, 0.7] {
            c.stage.go(to: CGPoint(x: 50_000, y: 50_000), zoom: z, rotation: r, animated: false)
            #expect(abs(c.stage.zoom - z) < 1e-6 && abs(c.stage.middle.x - 50_000) * z < 1)
            let p = CGPoint(x: 123, y: 456), q = c.stage.fromContent(c.stage.toContent(p))
            #expect(hypot(p.x - q.x, p.y - q.y) < 0.01, "zoom \(z), giro \(r)")
        } }
    }
    @Test func otherLayersFollowPastTheZoomLimit() async throws {
        let (c, w) = try await stage(); defer { w.isHidden = true }
        c.session.edit("livelli") { n in for l in [NoteLayer(name: "2"), NoteLayer(name: "3")] { n.content.layers.append(l); n[l.id] = .init() } }
        c.stage.reload(); c.stage.layoutIfNeeded()
        let a = c.stage.canvas; #expect(!a.bouncesZoom)
        // Il dito può spingere la tela attiva oltre il limite delle altre.
        a.maximumZoomScale = 9
        c.stage.go(to: CGPoint(x: 50_000, y: 50_000), zoom: 4.9, rotation: 0, animated: false)
        for z in [5.0, 6, 7.5, 7.5, 7.5, 5] {
            a.zoomScale = z; a.contentOffset = CGPoint(x: 50_000 * z - 300, y: 50_000 * z - 400)
            #expect(abs(c.stage.zoom - z) < 1e-6)
            for l in c.session.content.layers {
                let k = try #require(c.stage.canvas(l.id)), q = k.convert(CGPoint(x: 50_000 * k.zoomScale, y: 50_000 * k.zoomScale), to: c.stage)
                #expect(hypot(q.x - 300, q.y - 400) < 2, "zoom \(z): \(q)")
            }
        }
    }
    @Test func pencilKitSelectionStaysOff() async throws {
        let (c, w) = try await stage(); defer { w.isHidden = true }
        // Lo strumento scelto resta salvato tra un avvio e l'altro: qui serve una penna, accesa.
        c.penOn = true; c.use(.ink); try await Task.sleep(for: .milliseconds(300)); c.stage.refreshTools()
        var on: [String] = []
        func look(_ v: UIView) { on += (v.gestureRecognizers ?? []).filter { $0.isEnabled && $0.name?.contains("PencilKit") == true && $0 is UITapGestureRecognizer }.map { $0.name! }; v.subviews.forEach(look) }
        look(c.stage.canvas)
        #expect(on.isEmpty); #expect(c.stage.canvas.drawingGestureRecognizer.isEnabled)
    }
    @Test func pinStoresPointAndZoom() async throws {
        let (c, w) = try await stage(); defer { w.isHidden = true }
        c.stage.go(to: CGPoint(x: 50_000, y: 50_000), zoom: 2, rotation: 0, animated: false)
        c.addPin(at: CGPoint(x: 50_010, y: 50_020))
        let p = try #require(c.session.content.pins.first)
        #expect(p.point == CGPoint(x: 50_010, y: 50_020) && abs(p.zoom - 2) < 1e-6)
        c.stage.go(to: CGPoint(x: 49_000, y: 49_000), zoom: 1, rotation: 0, animated: false)
        c.stage.go(to: p.point, zoom: p.zoom, rotation: 0, animated: false)
        #expect(hypot(c.stage.middle.x - p.point.x, c.stage.middle.y - p.point.y) < 1)
    }
    @Test func typedTextIsNeverLost() async throws {
        let (c, w) = try await stage(); defer { w.isHidden = true }
        func texts() -> [String] { c.session.content.objects.compactMap { if case .text(let t, _) = $0.kind { t } else { nil } } }
        func type(_ t: String) { c.editor?.view.text = t; c.editor?.textViewDidChange(c.editor!.view) }
        c.insertText(); type("Cia"); try await Task.sleep(for: .seconds(0.7))
        #expect(texts() == ["Cia"])
        type("Ciao"); c.insert(.table([["a"]]), size: CGSize(width: 100, height: 40))
        #expect(texts() == ["Ciao"] && c.editor == nil)
        c.insertText(); type("due"); c.sheet = .paper
        #expect(texts() == ["Ciao", "due"] && c.editor == nil)
        c.session.undoLast(); #expect(texts() == ["Ciao", ""])
    }
    @Test func selectionCopiesAsText() async throws {
        let (c, w) = try await stage(); defer { w.isHidden = true }
        c.insert(.text("Ciao", .init()), size: CGSize(width: 100, height: 40))
        #expect(!c.selection.isEmpty)
        #expect(await c.selectedText() == "Ciao")
        c.select(.init()); await c.copyText()
        #expect(c.session.error != nil)
    }
    @Test func voiceOverFindsAndUsesObjects() async throws {
        let (c, w) = try await stage(); defer { w.isHidden = true }
        c.insert(.tape(color: "#FFCC00", revealed: false), size: CGSize(width: 100, height: 40)); c.select(.init())
        func found(_ v: UIView) -> [UIAccessibilityElement] { ((v as? ObjectsView)?.accessibilityElements as? [UIAccessibilityElement] ?? []) + v.subviews.flatMap(found) }
        try await Task.sleep(for: .milliseconds(300))
        let e = try #require(found(c.stage).first)
        #expect(e.accessibilityLabel == "Nastro, coperto")
        #expect(e.accessibilityActivate())
        #expect(c.session.content.objects.first?.spoken == "Nastro, scoperto")
        _ = e.accessibilityCustomActions?.last?.actionHandler?(e.accessibilityCustomActions!.last!)
        #expect(c.session.content.objects.isEmpty)
    }
    @Test func tapThatDeselectsLeavesNoInk() async throws {
        let (c, w) = try await stage(); defer { w.isHidden = true }
        func touch(_ s: PKStroke) {
            c.stage.canvasViewDidBeginUsingTool(c.stage.canvas)
            c.stage.canvas.drawing.strokes.append(s); c.stage.canvasViewDrawingDidChange(c.stage.canvas)
        }
        func count() -> Int { c.session.state[c.stage.active].strokes.count }
        let dot = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: [PKStrokePoint(location: CGPoint(x: 50_000, y: 50_000), timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: 1)], creationDate: .now))
        c.insert(.table([["a"]]), size: CGSize(width: 100, height: 40)); #expect(!c.selection.isEmpty)
        touch(dot); #expect(count() == 0 && c.selection.isEmpty && c.stage.canvas.drawing.strokes.isEmpty)
        touch(dot); #expect(count() == 1)
    }
    @Test func frameFollowsTheFinger() async throws {
        let (c, w) = try await stage(); defer { w.isHidden = true }
        c.newFrame(); let r = try #require(c.frame).rect, from = CGPoint(x: r.midX, y: r.midY)
        #expect(c.claims(c.stage.fromContent(from), pen: false))
        c.dragBegan(at: from); c.dragMoved([from, from + CGPoint(x: 30, y: 10)]); c.dragEnded([from + CGPoint(x: 30, y: 10)], cancelled: false)
        #expect(c.session.content.frames.first?.rect == r.offsetBy(dx: 30, dy: 10))
    }
    @Test func flushOnBackground() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.edit("tratto") { _ = $0.paste(strokes: [l: [hline(0, 0)]], objects: [], moved: .zero, to: l) }
        #expect(s.isDirty)
        try await s.flush()
        #expect(!s.isDirty)
        #expect(try NoteSession.load(s.package).state[l].strokes.count == 1)
    }
    @Test func largePhotoIsDownsampledOriginalKept() async throws {
        let s = try await session(), d = solid(.blue, 8064, 6048), b = try await s.put(d, ext: "png")
        #expect(try s.package.data(b) == d)
        let im = try #require(s.assets.image(b, maxPixel: 4096))
        #expect(max(im.size.width * im.scale, im.size.height * im.scale) <= 4096)
    }
    @Test func lassoGivesBackTheLastTool() async throws {
        let (c, w) = try await stage(); defer { w.isHidden = true }
        let p = c.palette.picker, inks = p.toolItems.filter { $0 is PKToolPickerInkingItem }, was = p.selectedToolItemIdentifier; defer { p.selectedToolItemIdentifier = was }
        for i in [inks[1].identifier, try #require(p.toolItems.first { $0 is PKToolPickerEraserItem }).identifier] {
            p.selectedToolItemIdentifier = i; c.use(.lasso); #expect(c.palette.mode == .lasso)
            c.use(.ink); #expect(p.selectedToolItemIdentifier == i)
        }
    }
    @Test func penOffScrollsInsteadOfWriting() async throws {
        let (c, w) = try await stage(), finger = c.fingerDraws; defer { w.isHidden = true; c.penOn = true; c.fingerDraws = finger }
        let pencil = NSNumber(value: UITouch.TouchType.pencil.rawValue)
        func pan() -> UIPanGestureRecognizer { c.stage.canvas.panGestureRecognizer }
        c.fingerDraws = true; c.use(.lasso); c.penOn = false
        try await Task.sleep(for: .milliseconds(300)); c.stage.reload()
        #expect(c.mode == .ink && !c.palette.picker.isVisible && !c.stage.canvas.drawingGestureRecognizer.isEnabled)
        #expect(pan().allowedTouchTypes.contains(pencil) && pan().minimumNumberOfTouches == 1)
        // Chiudere un pannello non deve far tornare la tavolozza.
        c.showTools(true); #expect(!c.palette.picker.isVisible)
        c.penOn = true
        #expect(c.stage.canvas.drawingGestureRecognizer.isEnabled && !pan().allowedTouchTypes.contains(pencil))
    }
    @Test func twoFingerTapsUndoAndRedo() async throws {
        let (c, w) = try await stage(); defer { w.isHidden = true }
        let g = c.stage.gestures!
        #expect(g.twin.numberOfTouchesRequired == 2 && g.twin.numberOfTapsRequired == 1)
        for i in 0..<3 { c.insert(.text("\(i)", .init()), size: CGSize(width: 100, height: 40)); try await Task.sleep(for: .milliseconds(50)) }
        var now = 100.0
        /// Quanti oggetti restano dopo ogni tocco di una serie veloce.
        func tap(_ n: Int) -> [Int] { now += 5; return (0..<n).map { _ in now += 0.2; g.twinTap(at: now); return c.session.content.objects.count } }
        #expect(tap(1) == [3])
        #expect(tap(2) == [3, 2])
        #expect(tap(3) == [2, 1, 3])
        #expect(tap(3) == [3, 2, 3])
        #expect(tap(4) == [3, 2, 3, 1])
        #expect(tap(6) == [1, 0, 2, 0, 0, 0])
        #expect(tap(3) == [0, 0, 1])
    }
}
