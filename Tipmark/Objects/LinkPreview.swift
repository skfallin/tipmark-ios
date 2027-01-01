import UIKit
import LinkPresentation

enum LinkPreview {
    /// Titolo e immagine della pagina. Va in rete solo quando si inserisce il link.
    static func load(_ url: URL) async throws -> (title: String?, image: Data?) {
        let p = LPMetadataProvider(); p.timeout = 12
        let m = try await p.startFetchingMetadata(for: url)
        let provider = m.imageProvider ?? m.iconProvider
        let im: UIImage? = await withCheckedContinuation { c in
            guard let provider, provider.canLoadObject(ofClass: UIImage.self) else { c.resume(returning: nil); return }
            _ = provider.loadObject(ofClass: UIImage.self) { o, _ in c.resume(returning: o as? UIImage) }
        }
        return (m.title, im?.jpegData(compressionQuality: 0.85))
    }
}

extension CanvasController {
    static let linkSize = CGSize(width: 320, height: 96)
    func insertLink(_ url: URL, at p: CGPoint? = nil) {
        guard Links.isWeb(url), let o = insert(.link(LinkCard(url: url, title: url.host() ?? url.absoluteString, detail: url.absoluteString)), size: Self.linkSize, at: p, name: String(localized: "Link")) else { return }
        refreshLink(o.id)
    }
    func refreshLink(_ id: UUID) {
        guard let o = session.content.objects.first(where: { $0.id == id }), case .link(let card) = o.kind else { return }
        Task {
            // Senza rete resta il riquadro con l'indirizzo.
            guard let r = try? await LinkPreview.load(card.url) else { return }
            var b: BlobID?
            if let d = r.image { b = try? await session.put(d, ext: "jpg") }
            session.quiet { c in
                guard let i = c.objects.firstIndex(where: { $0.id == id }), case .link(var l) = c.objects[i].kind, l.url == card.url else { return }
                l.title = r.title ?? l.title; l.image = b ?? l.image; c.objects[i].kind = .link(l)
            }
        }
    }
}
