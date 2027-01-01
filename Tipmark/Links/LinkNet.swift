import UIKit

enum LinkError: LocalizedError, Equatable {
    case badKey, noAccess, notFound, gone, offline, busy, rejected, unavailable, badAnswer, noFolder
    var errorDescription: String? {
        switch self {
        case .badKey: "La chiave manca o non è più valida. Controllala in Impostazioni, Collegamenti."
        case .noAccess: "La chiave non ha il permesso di scrivere qui."
        case .notFound: "La destinazione non esiste più, o la chiave non può aprirla. Scegline un'altra in Impostazioni, Collegamenti."
        case .gone: "La pagina di questa nota non c'è più in Notion, è nel cestino, o la chiave non può più aprirla."
        case .offline: "Non c'è connessione a internet."
        case .busy: "Troppe richieste in poco tempo. Riprova tra qualche minuto."
        case .rejected: "Il servizio ha respinto la richiesta."
        case .unavailable: "Il servizio non risponde. Riprova più tardi."
        case .badAnswer: "La risposta del servizio è illeggibile. Controlla se l'invio è arrivato prima di riprovare."
        case .noFolder: "Non riesco ad aprire la cartella di Obsidian. Sceglila di nuovo in Impostazioni, Collegamenti."
        }
    }
}

/// Ciò che si manda fuori: gli stessi blocchi dei documenti. Le immagini si preparano una alla volta.
struct LinkDraft: Sendable {
    var id: UUID, name: String, blocks: [Block]
    var image: @Sendable (BlobID) async throws -> Data
}

enum LinkNet {
    /// Una richiesta con chiave. Se il servizio chiede di aspettare, aspetta e riprova.
    static func json(_ r: URLRequest, token: String, _ net: URLSession) async throws -> [String: Any] {
        guard !token.isEmpty else { throw LinkError.badKey }
        var r = r; r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization"); r.timeoutInterval = 120
        for turn in 0... {
            let d: Data, a: HTTPURLResponse?
            do { (d, a) = try await AINet.fetch(r, net) } catch let e as AIError { throw e == .offline ? LinkError.offline : .unavailable }
            switch a?.statusCode ?? 0 {
            case 200..<300:
                guard let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { throw LinkError.badAnswer }
                return j
            case 429, 529:
                let wait = a?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 2
                guard turn < 3, wait <= 60 else { throw LinkError.busy }
                try await Task.sleep(for: .seconds(max(0.5, wait)))
            case 400, 409, 413, 422: throw LinkError.rejected
            case 401: throw LinkError.badKey
            case 403: throw LinkError.noAccess
            case 404: throw LinkError.notFound
            default: throw LinkError.unavailable
            }
        }
        throw LinkError.unavailable
    }
    /// Un'immagine in un formato che tutti aprono e sotto i 5 MB, il limite dei piani gratuiti di Notion.
    nonisolated static func fit(_ d: Data) async throws -> (data: Data, ext: String, mime: String) {
        let limit = 5_000_000
        if d.count <= limit {
            if d.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return (d, "png", "image/png") }
            if d.starts(with: [0xFF, 0xD8]) { return (d, "jpg", "image/jpeg") }
            if d.starts(with: Data("GIF8".utf8)) { return (d, "gif", "image/gif") }
        }
        guard let im = UIImage(data: d) else { throw CocoaError(.fileReadCorruptFile) }
        var k: CGFloat = 1
        while true {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
            let size = CGSize(width: max(1, im.size.width * im.scale * k), height: max(1, im.size.height * im.scale * k))
            let j = UIGraphicsImageRenderer(size: size, format: f).jpegData(withCompressionQuality: 0.85) { c in UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: size)); im.draw(in: CGRect(origin: .zero, size: size)) }
            if j.count <= limit { return (j, "jpg", "image/jpeg") }
            k *= 0.75
        }
    }
}
