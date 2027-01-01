import UIKit

enum LinkError: LocalizedError {
    case noFolder
    var errorDescription: String? { String(localized: "Non riesco ad aprire la cartella di Obsidian. Sceglila di nuovo in Impostazioni, Collegamenti.") }
}

/// Ciò che si manda fuori: gli stessi blocchi dei documenti. Le immagini si preparano una alla volta.
struct LinkDraft: Sendable {
    var id: UUID, name: String, blocks: [Block]
    var image: @Sendable (BlobID) async throws -> Data
}

enum LinkNet {
    /// Un'immagine in un formato che tutti aprono e sotto i 5 MB.
    nonisolated static func fit(_ d: Data) async throws -> (data: Data, ext: String) {
        let limit = 5_000_000
        if d.count <= limit {
            if d.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return (d, "png") }
            if d.starts(with: [0xFF, 0xD8]) { return (d, "jpg") }
            if d.starts(with: Data("GIF8".utf8)) { return (d, "gif") }
        }
        guard let im = UIImage(data: d) else { throw CocoaError(.fileReadCorruptFile) }
        var k: CGFloat = 1
        while true {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
            let size = CGSize(width: max(1, im.size.width * im.scale * k), height: max(1, im.size.height * im.scale * k))
            let j = UIGraphicsImageRenderer(size: size, format: f).jpegData(withCompressionQuality: 0.85) { c in UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: size)); im.draw(in: CGRect(origin: .zero, size: size)) }
            if j.count <= limit { return (j, "jpg") }
            k *= 0.75
        }
    }
}
