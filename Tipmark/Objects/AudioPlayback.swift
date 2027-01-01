import AVFoundation
import PencilKit
import SwiftUI

/// Ascolto di una registrazione: accende i tratti scritti in quel momento.
@MainActor @Observable final class AudioPlayback {
    let id: UUID
    private(set) var time = 0.0
    private(set) var playing = false
    var rate: Float = 1 { didSet { if playing { player.rate = rate } } }
    @ObservationIgnored let timeline: AudioTimeline
    @ObservationIgnored private let player: AVAudioPlayer
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private let light: ([PKStroke]) -> Void
    @ObservationIgnored private var lit: [UUID] = []
    var duration: Double { player.duration }

    init(id: UUID, file: URL, timeline: AudioTimeline, light: @escaping ([PKStroke]) -> Void) throws {
        self.id = id; self.timeline = timeline; self.light = light
        player = try AVAudioPlayer(contentsOf: file); player.enableRate = true; player.prepareToPlay()
    }
    func play() {
        if time >= duration - 0.05 { seek(0) }
        playing = true
        clock?.cancel()
        clock = Task { [weak self] in
            await AudioUse.listen()
            if !Task.isCancelled { self?.sound() }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                guard let self, !Task.isCancelled else { return }
                if !player.isPlaying { playing = false; if time > duration - 0.5 { time = duration }; show([]); return }
                time = player.currentTime; show(timeline.strokes(at: time))
            }
        }
    }
    private func sound() { player.rate = rate; player.play() }
    func pause() { player.pause(); playing = false; clock?.cancel() }
    func stop() { pause(); show([]) }
    func seek(_ t: Double) { let x = min(max(t, 0), duration); player.currentTime = x; time = x; show(timeline.strokes(at: x)) }
    private func show(_ s: [PKStroke]) { let n = s.map(\.id); if n != lit { lit = n; light(s) } }
}

extension CanvasController {
    private var visibleStrokes: [PKStroke] { session.content.layers.filter { !$0.hidden }.flatMap { session.state[$0.id].strokes } }

    func play(_ id: UUID, at t: Double = 0) {
        guard case .audio(let a)? = object(id)?.kind else { return }
        if recorder != nil || starting != nil { session.error = String(localized: "Ferma la registrazione per riascoltare."); return }
        if playback?.id != id {
            playback?.stop()
            do {
                playback = try AudioPlayback(id: id, file: session.package.blobURL(a.blob), timeline: AudioTimeline(clip: a, strokes: visibleStrokes)) { [weak self] s in
                    self?.stage.chrome.glow = s.map { UIBezierPath.line($0.samples(6)) }
                }
            } catch { playback = nil; session.error = String(localized: "Audio non leggibile. ") + error.localizedDescription; return }
        }
        playback?.seek(t); playback?.play()
    }
    func stopPlayback() { playback?.stop(); playback = nil }
    /// Registrazione e momento in cui è nato un tratto.
    func moment(of s: PKStroke) -> (UUID, Double)? {
        let clips = session.content.objects.compactMap { o in if case .audio(let a) = o.kind { (o.id, a) } else { nil } }
        for (id, a) in clips.sorted(by: { a, _ in a.0 == playback?.id }) { if let t = AudioTimeline.time(of: s, in: a) { return (id, t) } }
        return nil
    }
    /// Durante l'ascolto, toccare un tratto porta al momento in cui è stato scritto.
    func replay(at p: CGPoint) -> Bool {
        guard playback != nil else { return false }
        let d = 14 / stage.zoom
        guard let s = visibleStrokes.last(where: { s in s.renderBounds.insetBy(dx: -d, dy: -d).contains(p) && s.samples(4).contains { $0.distance(p) < d } }), let (id, t) = moment(of: s) else { return false }
        play(id, at: t); return true
    }
    var selectedMoment: (UUID, Double)? {
        selection.pick(session.state).strokes.values.joined().compactMap(moment(of:)).min { $0.1 < $1.1 }
    }
}
private extension UIBezierPath {
    static func line(_ p: [CGPoint]) -> UIBezierPath {
        let b = UIBezierPath(); guard let a = p.first else { return b }
        b.move(to: a); if p.count == 1 { b.addLine(to: a) }; p.dropFirst().forEach { b.addLine(to: $0) }; return b
    }
}

struct RecordingBar: View {
    let c: CanvasController
    var body: some View {
        HStack(spacing: 10) {
            if let r = c.recorder {
                Image(systemName: "record.circle").foregroundStyle(.red).symbolEffect(.pulse).accessibilityHidden(true)
                Text(r.start, style: .timer).monospacedDigit().accessibilityLabel("Registrazione in corso")
            } else { ProgressView(); Text("Accendo il microfono…") }
            Button(c.recorder == nil ? "Annulla" : "Ferma", systemImage: c.recorder == nil ? "xmark" : "stop.fill") { Task { await c.finishRecording() } }.frame(minHeight: 44).contentShape(.rect)
        }.padding(.horizontal, 16).glassEffect()
    }
}
struct PlaybackBar: View {
    let c: CanvasController; @Bindable var p: AudioPlayback
    var body: some View {
        // Chiuso il Duo non ci sta tutto in fila: il cursore va sopra.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { transport; slider.frame(minWidth: 140); extras }
            VStack(spacing: 0) { slider.padding(.horizontal, 8).padding(.top, 8); HStack(spacing: 4) { transport; Spacer(); extras } }
        }.padding(.horizontal, 8).frame(maxWidth: 620).glassEffect(.regular, in: .rect(cornerRadius: 26))
    }
    @ViewBuilder private var transport: some View {
            icon(String(localized: "Indietro di 10 secondi"), "gobackward.10") { p.seek(p.time - 10) }
            icon(p.playing ? String(localized: "Pausa") : String(localized: "Riproduci"), p.playing ? "pause.fill" : "play.fill") { p.playing ? p.pause() : p.play() }
            icon(String(localized: "Avanti di 10 secondi"), "goforward.10") { p.seek(p.time + 10) }
    }
    private var slider: some View {
        HStack(spacing: 4) {
            Text(ObjectRenderer.duration(p.time)).font(.footnote).monospacedDigit().accessibilityHidden(true)
            Slider(value: Binding(get: { p.time }, set: { p.seek($0) }), in: 0...max(p.duration, 0.1)).accessibilityLabel("Momento").accessibilityValue(ObjectRenderer.duration(p.time))
            Text(ObjectRenderer.duration(p.duration)).font(.footnote).monospacedDigit().accessibilityLabel("Durata \(ObjectRenderer.duration(p.duration))")
        }
    }
    @ViewBuilder private var extras: some View {
            Menu { Picker("Velocità", selection: $p.rate) { ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { Text("\($0.formatted())×").tag($0) } } } label: { Text("\(p.rate.formatted())×").font(.footnote).frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("Velocità")
            icon(String(localized: "Trascrizione"), "text.quote") { c.sheet = .transcript(p.id) }
            icon(String(localized: "Chiudi"), "xmark") { c.stopPlayback() }
    }
    private func icon(_ t: String, _ s: String, _ f: @escaping () -> Void) -> some View { Button(t, systemImage: s, action: f).labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
}
struct TranscriptPanel: View {
    let c: CanvasController; let id: UUID
    var body: some View {
        Panel(title: String(localized: "Trascrizione")) {
            List {
                if case .audio(let a)? = c.object(id)?.kind {
                    if c.transcribing.contains(id) { HStack(spacing: 12) { ProgressView(); Text("Trascrivo sul telefono…") } }
                    else if a.transcript.isEmpty {
                        Section { Button("Trascrivi", systemImage: "text.quote") { Task { await c.transcribe(id) } } } footer: { Text("La voce resta sul telefono. La prima volta può servire scaricare da Apple il modello della lingua.") }
                    } else {
                        Text(a.transcript).textSelection(.enabled)
                        Button("Copia", systemImage: "doc.on.doc") { UIPasteboard.general.string = a.transcript }
                        Button("Metti nella nota come testo", systemImage: "textformat") { let t = a.transcript; c.sheet = nil; c.insertText(t, edit: false) }
                        Button("Trascrivi di nuovo", systemImage: "arrow.clockwise") { Task { await c.transcribe(id) } }
                    }
                }
            }
        }
    }
}
