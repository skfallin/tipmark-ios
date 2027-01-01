import Testing
import AVFoundation
import PencilKit
@testable import Tipmark

@MainActor struct AudioTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var clip: AudioClip { AudioClip(blob: "x.aac", start: start, duration: 10) }
    func stroke(_ after: Double) -> PKStroke { ink([.zero, CGPoint(x: 20, y: 0)], created: start.addingTimeInterval(after)) }

    @Test func strokeMapsToAudioTime() throws {
        let a = stroke(3), b = stroke(6)
        #expect(abs(try #require(AudioTimeline.time(of: a, in: clip)) - 3) < 0.001)
        let t = AudioTimeline(clip: clip, strokes: [a, b])
        #expect(t.strokes(at: 3.1).map(\.id) == [a.id]); #expect(t.strokes(at: 5).isEmpty)
    }
    @Test func strokeOutsideClipIsNil() {
        #expect(AudioTimeline.time(of: stroke(-1), in: clip) == nil); #expect(AudioTimeline.time(of: stroke(11), in: clip) == nil)
    }
    @Test func movedStrokeKeepsTime() async throws {
        let s = try await session(), l = s.content.activeLayer, k = stroke(4)
        s.ink(l, PKDrawing(strokes: [k]), first: true)
        s.edit("Sposta") { Selection(strokes: [k.id]).apply(CGAffineTransform(translationX: 200, y: 50), to: &$0) }
        let m = try #require(s.state[l].strokes.first)
        #expect(m.renderBounds.minX > 150); #expect(abs(try #require(AudioTimeline.time(of: m, in: clip)) - 4) < 0.001)
        let saved = try #require(try PKDrawing(data: s.state[l].dataRepresentation()).strokes.first)
        #expect(abs(try #require(AudioTimeline.time(of: saved, in: clip)) - 4) < 0.001)
    }
    /// Una chiusura forzata tronca il file: quello che c'è deve restare leggibile ed entrare nella nota.
    @Test func brokenOffRecordingIsRecovered() async throws {
        let s = try await session(), file = AudioRecorder.url(note: s.id, start: start)
        try FileManager.default.createDirectory(at: AudioRecorder.folder, withIntermediateDirectories: true)
        try autoreleasepool {
            let f = try AVAudioFile(forWriting: file, settings: AudioRecorder.settings), b = try #require(AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 44_100 * 4))
            b.frameLength = b.frameCapacity
            for i in 0..<Int(b.frameLength) { b.floatChannelData![0][i] = sin(Float(i) * 0.06) * 0.3 }
            try f.write(from: b)
        }
        let whole = try Data(contentsOf: file); try whole.prefix(whole.count / 2 + 7).write(to: file)
        let left = AudioRecorder.duration(of: file); #expect(left > 1 && left < 3)
        let c = CanvasController(session: s); await c.recoverRecordings()
        guard case .audio(let a)? = s.content.objects.first?.kind else { Issue.record("nessun audio"); return }
        #expect(abs(a.duration - left) < 0.1); #expect(abs(a.start.timeIntervalSince(start)) < 0.01)
        #expect(!FileManager.default.fileExists(atPath: file.path)); #expect(try abs(AVAudioPlayer(contentsOf: s.package.blobURL(a.blob)).duration - a.duration) < 0.1)
        // Un tocco lo fa sentire e lo sceglie; il secondo non lo deseleziona. Eliminarlo ferma l'ascolto, annulla lo riporta.
        let o = s.content.objects[0]
        for _ in 0..<2 { c.tapped(o.frame.mid, at: o.frame.mid); #expect(c.playback?.id == o.id); #expect(c.selection.objects == [o.id]) }
        c.deleteSelection(); #expect(s.content.objects.isEmpty); #expect(c.playback == nil)
        s.undoLast(); #expect(s.content.objects.map(\.id) == [o.id])
        await s.close()
    }
}
