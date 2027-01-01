import AVFoundation
import Observation
import PencilKit

/// Lega ogni tratto al momento della registrazione in cui è stato scritto.
struct AudioTimeline {
    let clip: AudioClip
    private let spans: [(stroke: PKStroke, from: TimeInterval, to: TimeInterval)]
    init(clip: AudioClip, strokes: [PKStroke]) {
        self.clip = clip
        spans = strokes.compactMap { s in Self.time(of: s, in: clip).map { (s, $0, $0 + (s.path.last?.timeOffset ?? 0) + Self.linger) } }
    }
    /// Quanto resta acceso un tratto dopo che è finito.
    static let linger = 0.8
    static func time(of s: PKStroke, in clip: AudioClip) -> TimeInterval? {
        let t = s.path.creationDate.timeIntervalSince(clip.start)
        return t >= 0 && t <= clip.duration ? t : nil
    }
    func strokes(at t: TimeInterval) -> [PKStroke] { spans.filter { $0.from <= t && t <= $0.to }.map(\.stroke) }
}

enum AudioUse {
    /// Prepara l'ascolto senza disturbare una registrazione in corso.
    @concurrent static func listen() async {
        let s = AVAudioSession.sharedInstance()
        if s.category != .playAndRecord { try? s.setCategory(.playback) }
        try? s.setActive(true)
    }
}

/// Registra in un file ADTS: ogni pezzo sta in piedi da solo, quindi il file si legge anche se l'app viene chiusa a metà.
@MainActor @Observable final class AudioRecorder: NSObject, AVAudioRecorderDelegate {
    let file: URL
    private(set) var start = Date.now
    let place: CGPoint
    @ObservationIgnored private let recorder: AVAudioRecorder
    @ObservationIgnored private var watch: NSObjectProtocol?
    @ObservationIgnored private let ended: () -> Void

    static let folder = URL.applicationSupportDirectory.appending(path: "Registrazioni")
    static let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000]
    static func url(note: UUID, start: Date) -> URL { folder.appending(path: "\(note.uuidString)_\(Int(start.timeIntervalSince1970 * 1000)).aac") }
    /// Registrazioni di questa nota rimaste a metà.
    static func leftovers(of note: UUID, in folder: URL = folder) -> [(url: URL, start: Date)] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return all.compactMap { u in
            let p = u.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard p.count == 2, p[0] == note.uuidString, let ms = Double(p[1]) else { return nil }
            return (u, Date(timeIntervalSince1970: ms / 1000))
        }
    }
    static func duration(of file: URL) -> Double {
        guard let f = try? AVAudioFile(forReading: file) else { return 0 }
        return Double(f.length) / f.processingFormat.sampleRate
    }
    /// Copia in M4A: di un ADTS il lettore di sistema stima male durata e posizione, e i tratti andrebbero fuori tempo.
    @concurrent static func m4a(_ file: URL) async throws -> URL {
        let out = URL.temporaryDirectory.appending(path: UUID().uuidString + ".m4a"), from = try AVAudioFile(forReading: file)
        do {
            var s = settings; s[AVSampleRateKey] = from.processingFormat.sampleRate; s[AVNumberOfChannelsKey] = from.processingFormat.channelCount
            let to = try AVAudioFile(forWriting: out, settings: s)
            guard let b = AVAudioPCMBuffer(pcmFormat: from.processingFormat, frameCapacity: 65_536) else { throw CocoaError(.fileReadUnknown) }
            while from.framePosition < from.length { try from.read(into: b); if b.frameLength == 0 { break }; try to.write(from: b) }
            to.close()
            return out
        } catch { try? FileManager.default.removeItem(at: out); throw error }
    }

    /// `ended` arriva se il sistema interrompe la registrazione, per esempio con una chiamata.
    init(note: UUID, place: CGPoint, ended: @escaping () -> Void) async throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        file = Self.url(note: note, start: .now); self.place = place; self.ended = ended
        recorder = try AVAudioRecorder(url: file, settings: Self.settings)
        super.init()
        recorder.delegate = self
        do { start = try await Self.begin(recorder) } catch { await stop(); try? FileManager.default.removeItem(at: file); throw error }
        watch = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
            guard n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { ended() }
        }
    }
    func stop() async {
        if let watch { NotificationCenter.default.removeObserver(watch) }; watch = nil
        recorder.delegate = nil
        await Self.end(recorder)
    }
    /// Accendere e spegnere il microfono può richiedere secondi (cuffie, altre app): mai sul filo principale. Restituisce l'istante del primo suono.
    @concurrent private static func begin(_ r: AVAudioRecorder) async throws -> Date {
        let s = AVAudioSession.sharedInstance()
        try s.setCategory(.playAndRecord, options: [.defaultToSpeaker, .allowBluetoothHFP]); try s.setActive(true)
        guard r.record() else { throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: String(localized: "Il microfono non è disponibile.")]) }
        return Date.now - r.currentTime
    }
    @concurrent private static func end(_ r: AVAudioRecorder) async {
        r.stop()
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback); try? s.setActive(false, options: .notifyOthersOnDeactivation)
    }
    nonisolated func audioRecorderDidFinishRecording(_ r: AVAudioRecorder, successfully ok: Bool) { Task { @MainActor in self.ended() } }
    nonisolated func audioRecorderEncodeErrorDidOccur(_ r: AVAudioRecorder, error: Error?) { Task { @MainActor in self.ended() } }
}

// MARK: nella nota
extension CanvasController {
    func startRecording() async {
        guard recorder == nil, starting == nil, !session.readOnly else { return }
        guard await AVAudioApplication.requestRecordPermission() else { session.error = String(localized: "Tipmark non può usare il microfono. Puoi permetterlo in Impostazioni › App › Tipmark."); return }
        guard recorder == nil, starting == nil else { return }
        let turn = UUID(); starting = turn
        playback?.stop(); playback = nil
        let v = stage.visibleRect, z = stage.zoom
        do {
            let r = try await AudioRecorder(note: session.id, place: CGPoint(x: v.minX + 170 / z, y: v.minY + 140 / z)) { [weak self] in Task { await self?.finishRecording() } }
            // Annullata, o nota chiusa, mentre il microfono si accendeva.
            guard starting == turn else { await r.stop(); try? FileManager.default.removeItem(at: r.file); return }
            starting = nil; recorder = r
        } catch { guard starting == turn else { return }; starting = nil; session.error = String(localized: "Registrazione non partita. ") + error.localizedDescription }
    }
    func finishRecording() async {
        starting = nil
        guard let r = recorder else { return }
        recorder = nil; await r.stop()
        await keep(r.file, start: r.start, at: r.place)
    }
    /// Riprende le registrazioni interrotte da una chiusura e trascrive ciò che manca, se il modello è già sul telefono.
    func recoverRecordings() async {
        guard !session.readOnly else { return }
        for l in AudioRecorder.leftovers(of: session.id) where l.url != recorder?.file { await keep(l.url, start: l.start, at: stage.middle) }
        guard await Transcriber.isReady else { return }
        for o in session.content.objects { if case .audio(let a) = o.kind, a.transcript.isEmpty, !session.closed { await transcribe(o.id, asked: false) } }
    }
    private func keep(_ file: URL, start: Date, at p: CGPoint) async {
        let known = session.content.objects.contains { if case .audio(let a) = $0.kind { abs(a.start.timeIntervalSince(start)) < 0.01 } else { false } }
        guard AudioRecorder.duration(of: file) > 0, !known else { try? FileManager.default.removeItem(at: file); return }
        do {
            // Se la copia non riesce entra l'originale: meglio un tempo impreciso che perdere l'audio.
            let copy = try? await AudioRecorder.m4a(file), sound = copy ?? file, d = AudioRecorder.duration(of: sound)
            defer { if let copy { try? FileManager.default.removeItem(at: copy) } }
            let b = try await session.put(try Data(contentsOf: sound, options: .mappedIfSafe), ext: sound.pathExtension)
            let l = session.content.layers.first { $0.id == session.content.activeLayer && session.state.isEditable($0.id) } ?? session.content.layers.first { session.state.isEditable($0.id) } ?? session.content.layers[0]
            let o = CanvasObject(layer: l.id, frame: CGRect(center: p, size: CGSize(width: 300, height: 48)), kind: .audio(AudioClip(blob: b, start: start, duration: d)))
            guard session.edit(String(localized: "Audio"), { $0.content.objects.append(o) }) != nil else { return }
            try await session.flush()
            try? FileManager.default.removeItem(at: file)
            if await Transcriber.isReady { Task { await transcribe(o.id, asked: false) } }
        } catch { session.error = String(localized: "L'audio è al sicuro, ma non è entrato nella nota: riapri la nota per riprovare. ") + error.localizedDescription }
    }
    /// `asked`: l'hai chiesto tu. Un tentativo automatico fallito non disturba.
    func transcribe(_ id: UUID, asked: Bool = true) async {
        guard case .audio(let a)? = object(id)?.kind, !transcribing.contains(id), let u = try? session.package.blobURL(a.blob) else { return }
        transcribing.insert(id); defer { transcribing.remove(id) }
        do {
            let t = try await Transcriber.text(of: u)
            session.quiet { c in
                guard let i = c.objects.firstIndex(where: { $0.id == id }), case .audio(var a) = c.objects[i].kind, a.transcript != t else { return }
                a.transcript = t; c.objects[i].kind = .audio(a)
            }
        } catch { if asked { session.error = String(localized: "Trascrizione non riuscita. ") + error.localizedDescription } }
    }
}
