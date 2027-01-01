import PencilKit

/// Riconoscimento della scrittura sul telefono. Nel simulatore non legge nulla.
enum Handwriting {
    static let languages = [Locale.Language(identifier: "it-IT"), Locale.Language(identifier: "en-US")]
    static func reader(_ d: PKDrawing) async -> PKStrokeRecognizer {
        let r = PKStrokeRecognizer(preferredLanguages: languages); await r.updateDrawing(d); return r
    }
    static func text(_ d: PKDrawing) async -> String { d.strokes.isEmpty ? "" : await reader(d).recognizedText() ?? "" }
}
