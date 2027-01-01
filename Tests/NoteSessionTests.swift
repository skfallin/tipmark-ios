import Testing
import Foundation
import PencilKit
@testable import Tipmark

@MainActor struct NoteSessionTests {
    @Test func savesWithinTwoSeconds() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.ink(l, PKDrawing(strokes: [hline(0, 0)]))
        // Continua a scrivere: il tetto di 1,5 s deve scattare lo stesso.
        for i in 1...17 { try await Task.sleep(for: .milliseconds(100)); s.ink(l, PKDrawing(strokes: (0...i).map { hline(0, CGFloat($0) * 20) })) }
        try await Task.sleep(for: .milliseconds(250))
        let saved = try NoteSession.load(s.package)
        #expect(saved.state[l].strokes.count >= 10)
    }
    @Test func reopensIdentical() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.ink(l, PKDrawing(strokes: [hline(10, 10), hline(10, 50)]))
        s.edit("Testo") { $0.content.objects.append(CanvasObject(layer: l, frame: CGRect(x: 0, y: 0, width: 100, height: 40), kind: .text("ciao", TextStyle()))) }
        s.viewport = Viewport(center: CGPoint(x: 5, y: 6), zoom: 2, rotation: 0.1)
        await s.close()
        let r = try await NoteSession(library: s.library, id: s.id)
        #expect(r.state[l].strokes.map(\.id) == s.state[l].strokes.map(\.id))
        #expect(r.content.objects == s.content.objects); #expect(r.viewport == s.viewport); #expect(!r.isDirty)
    }
    @Test func untouchedDrawingIsNotRewritten() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.ink(l, PKDrawing(strokes: [hline(0, 0)])); try await s.flush()
        let before = try s.package.content().layers[0].drawing
        s.edit("Puntina") { $0.content.pins.append(Pin(point: .zero, zoom: 1)) }; try await s.flush()
        #expect(try s.package.content().layers[0].drawing == before); #expect(before != nil)
    }
    /// Con l'app chiusa di forza la data non deve restare quella del primo salvataggio.
    @Test func longSessionKeepsTheDateFresh() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.ink(l, PKDrawing(strokes: [hline(0, 0)])); try await s.flush()
        try s.library.update(s.id) { $0.modified = .now - 300 }
        s.ink(l, PKDrawing(strokes: [hline(0, 0), hline(0, 20)])); try await s.flush()
        #expect(try #require(s.library.items[s.id]).modified > .now - 5)
    }
    @Test func saveErrorKeepsDirtyAndReports() async throws {
        let lib = try Library(root: tempDir()), i = try lib.create(.note, name: "n", in: nil)
        var p = lib.package(i.id)
        p.writer = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        let s = try await NoteSession(library: lib, id: i.id, package: p), l = s.content.activeLayer
        s.ink(l, PKDrawing(strokes: [hline(0, 0)]))
        await #expect(throws: (any Error).self) { try await s.flush() }
        #expect(s.isDirty); #expect(s.error?.hasPrefix(NoteSession.saveFailed) == true); #expect(s.state[l].strokes.count == 1)
    }
    @Test func undoCoversObjectsAndStrokesInOrder() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.ink(l, PKDrawing(strokes: [hline(0, 0)]))
        s.edit("Oggetto") { $0.content.objects.append(CanvasObject(layer: l, frame: .zero, kind: .tape(color: "D9B13B", revealed: false))) }
        s.ink(l, PKDrawing(strokes: [hline(0, 0), hline(0, 40)]))
        s.undoLast(); #expect(s.state[l].strokes.count == 1); #expect(s.content.objects.count == 1)
        s.undoLast(); #expect(s.content.objects.isEmpty); #expect(s.state[l].strokes.count == 1)
        s.undoLast(); #expect(s.state[l].strokes.isEmpty); #expect(!s.canUndo)
        for _ in 0..<3 { s.redoLast() }
        #expect(s.state[l].strokes.count == 2); #expect(s.content.objects.count == 1); #expect(!s.canRedo)
    }
    @Test func missingDrawingIsKeptAndLocked() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.ink(l, PKDrawing(strokes: [hline(0, 0)])); await s.close()
        let b = try #require(try s.package.content().layers[0].drawing)
        try FileManager.default.removeItem(at: s.package.blobURL(b))
        let r = try await NoteSession(library: s.library, id: s.id)
        #expect(r.broken[l] != nil); #expect(!r.canDraw(on: l))
        r.edit("Puntina") { $0.content.pins.append(Pin(point: .zero, zoom: 1)) }; try await r.flush()
        #expect(try r.package.content().layers[0].drawing == b)
    }
    @Test func restoresOldVersion() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.ink(l, PKDrawing(strokes: [hline(0, 0)])); try await s.flush()
        try s.package.snapshot(now: .now.addingTimeInterval(-600))
        let v = try #require(s.package.versions().last)
        s.ink(l, PKDrawing()); try await s.flush()
        #expect(s.state[l].strokes.isEmpty)
        try await s.restore(v)
        #expect(s.state[l].strokes.count == 1)
    }
    @Test func aClosedNoteCannotOverwriteNewerWork() async throws {
        let old = try await session(), l = old.content.activeLayer
        #expect(await old.close())
        let new = try await NoteSession(library: old.library, id: old.id)
        new.ink(l, PKDrawing(strokes: [hline(0, 0)])); try await new.flush()
        old.quiet { $0.layers[0].name = "vecchio" }
        #expect(old.edit("Tardi") { $0.content.layers[0].name = "vecchio" } == nil)
        old.ink(l, PKDrawing()); old.viewport = Viewport(center: .zero, zoom: 3, rotation: 0)
        try await old.flush()
        #expect(try NoteSession.load(old.package).state[l].strokes.count == 1)
    }
    @Test func closingWaitsForWhatIsBeingInserted() async throws {
        let s = try await session()
        s.hold { try? await Task.sleep(for: .milliseconds(200)); s.edit("Foto") { $0.content.layers[0].name = "arrivata" } }
        #expect(await s.close())
        #expect(try NoteSession.load(s.package).state.content.layers[0].name == "arrivata")
    }
    @Test func aFailedSaveOnClosingKeepsTheWork() async throws {
        let app = try AppModel(root: tempDir()), fm = FileManager.default
        app.newNote("Piena", in: nil)
        let id = try #require(app.path.last); try await app.open(id)
        let s = try #require(app.canvas?.session), l = s.content.activeLayer, dir = s.package.url
        s.ink(l, PKDrawing(strokes: [hline(0, 0)]))
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        try? fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.appending(path: "blobs").path)
        app.path = []
        for _ in 0..<40 where app.error == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(app.error != nil); #expect(app.cloud.busy(id))
        app.path = [id]; try await app.open(id)
        #expect(app.canvas?.session.state[l].strokes.count == 1)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.appending(path: "blobs").path)
        try await app.canvas?.session.flush()
        #expect(try NoteSession.load(s.package).state[l].strokes.count == 1)
    }
    @Test func pagesStayPutWhileALayerIsMissing() async throws {
        var c = NoteContent(layout: .paged); c.pages = [Page(), Page()]
        let a = try await session(c), l = a.content.activeLayer
        a.ink(l, PKDrawing(strokes: [hline(0, 0)])); await a.close()
        let b = try #require(try a.package.content().layers[0].drawing); try FileManager.default.removeItem(at: a.package.blobURL(b))
        let s = try await NoteSession(library: a.library, id: a.id), before = s.content.pages
        s.arrange("Elimina pagina") { $0.removeFirst() }
        #expect(s.content.pages == before); #expect(s.error != nil)
    }
}
