import UIKit
import Vision

/// Una riga letta in un'immagine; `box` va da 0 a 1 con l'origine in alto a sinistra.
struct OCRLine: Codable, Equatable, Sendable { var text: String; var box: CGRect }

/// Legge il testo di foto e scansioni sul telefono. Il risultato dipende solo dal contenuto, quindi resta in cache.
enum OCR {
    static let folder = URL.cachesDirectory.appending(path: "Testo letto")
    static func lines(_ key: String, image: () async -> CGImage?) async -> [OCRLine] {
        // La chiave è il nome di un allegato, con in coda la pagina per i PDF.
        guard Package.isBlob(key) else { return [] }
        let u = folder.appending(path: key + ".json")
        if let d = try? Data(contentsOf: u), let l = try? JSONDecoder().decode([OCRLine].self, from: d) { return l }
        guard !Task.isCancelled, let im = await image(), let l = try? await read(im) else { return [] }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: u, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        return l
    }
    static func read(_ im: CGImage) async throws -> [OCRLine] {
        var r = RecognizeTextRequest()
        r.recognitionLevel = .accurate; r.usesLanguageCorrection = true
        r.recognitionLanguages = Handwriting.languages
        return try await r.perform(on: im).map { OCRLine(text: $0.transcript, box: $0.boundingBox.verticallyFlipped().cgRect) }
    }
}
extension CGRect {
    /// Da misure 0…1 a questo rettangolo.
    func part(_ u: CGRect) -> CGRect { CGRect(x: minX + u.minX * width, y: minY + u.minY * height, width: u.width * width, height: u.height * height) }
}
