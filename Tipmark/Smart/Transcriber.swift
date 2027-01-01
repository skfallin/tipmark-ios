import AVFoundation
import Speech

/// Trascrizione sul telefono: l'audio non esce mai dal dispositivo.
enum Transcriber {
    struct Unavailable: LocalizedError { var errorDescription: String? { String(localized: "La trascrizione non è disponibile su questo dispositivo per la tua lingua.") } }
    private static func module() async throws -> any SpeechModule {
        // Le lingue del telefono, in ordine: `Locale.current` segue quella dell'app, non quella di chi parla.
        for l in (Locale.preferredLanguages + ["it_IT"]).map(Locale.init(identifier:)) {
            if SpeechTranscriber.isAvailable, let x = await SpeechTranscriber.supportedLocale(equivalentTo: l) { return SpeechTranscriber(locale: x, preset: .transcription) }
            if let x = await DictationTranscriber.supportedLocale(equivalentTo: l) { return DictationTranscriber(locale: x, preset: .longDictation) }
        }
        throw Unavailable()
    }
    /// Il modello della lingua è già sul telefono: si può trascrivere senza scaricare niente.
    static var isReady: Bool {
        get async { guard let m = try? await module() else { return false }; return await AssetInventory.status(forModules: [m]) == .installed }
    }
    /// Se manca, scarica prima il modello della lingua da Apple.
    static func text(of file: URL) async throws -> String {
        let m = try await module()
        if let r = try await AssetInventory.assetInstallationRequest(supporting: [m]) { try await r.downloadAndInstall() }
        let input = try AVAudioFile(forReading: file)
        let words = Task {
            var out = ""
            if let t = m as? SpeechTranscriber { for try await r in t.results { out += String(r.text.characters) } }
            else if let t = m as? DictationTranscriber { for try await r in t.results { out += String(r.text.characters) } }
            return out.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        do {
            let a = SpeechAnalyzer(modules: [m])
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [m]) else { throw Unavailable() }
            if let end = try await a.analyzeSequence(pieces(of: input, as: format)) { try await a.finalizeAndFinish(through: end) } else { await a.cancelAndFinishNow() }
        } catch { words.cancel(); throw error }
        return try await words.value
    }
    /// Il riconoscimento accetta solo il suo formato: il file si legge e si converte un pezzo alla volta, anche se dura ore.
    private static func pieces(of f: AVAudioFile, as format: AVAudioFormat) -> AsyncThrowingStream<AnalyzerInput, Error> {
        let c = AnalyzerInputConverter(analyzerFormat: format)
        var ready: [AnalyzerInput] = [], done = false
        return AsyncThrowingStream {
            while ready.isEmpty, !done {
                if f.framePosition < f.length, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 32_768) {
                    try f.read(into: b)
                    if b.frameLength > 0 { ready = try c.convert(b, at: nil); continue }
                }
                done = true; ready = try c.flush()
            }
            return ready.isEmpty ? nil : ready.removeFirst()
        }
    }
}
