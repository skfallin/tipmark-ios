import UIKit
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

extension CanvasController {
    /// Riquadro centrato che occupa circa il 60% di ciò che si vede.
    func fitted(_ s: CGSize) -> CGSize {
        let v = stage.visibleRect, w = min(v.width, stage.pages.first?.width ?? v.width)
        let k = min(w * 0.6 / max(s.width, 1), v.height * 0.6 / max(s.height, 1))
        return CGSize(width: max(s.width * k, 24), height: max(s.height * k, 24))
    }
    /// L'originale si conserva com'è; a schermo va una copia ridotta.
    func insertImage(_ data: Data, at p: CGPoint? = nil) async {
        guard let size = Assets.size(of: data) else { session.error = String(localized: "Questo file non è un'immagine leggibile."); return }
        let type = Assets.type(of: data)
        do { let b = try await session.put(data, ext: type); insert(.image(b), size: fitted(size), at: p, name: String(localized: "Immagine")) } catch { session.error = error.localizedDescription }
    }
    func insertVideo(_ url: URL) async {
        do {
            let asset = AVURLAsset(url: url), gen = AVAssetImageGenerator(asset: asset); gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width: 1600, height: 1600)
            let im = UIImage(cgImage: try await gen.image(at: .zero).image)
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let b = try await session.put(data, ext: url.pathExtension.lowercased()), poster = try await session.put(im.jpegData(compressionQuality: 0.85) ?? Data(), ext: "jpg")
            insert(.video(b, poster: poster), size: fitted(im.size), name: String(localized: "Video"))
        } catch { session.error = String(localized: "Video non leggibile. ") + error.localizedDescription }
    }
    func insertFile(_ url: URL) async {
        let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .audiovisualContent) == true { await insertVideo(url); return }
        do { let d = try Data(contentsOf: url); await insertImage(d) } catch { session.error = error.localizedDescription }
    }
}

extension Assets {
    /// Estensione del formato vero dell'immagine.
    static func type(of d: Data) -> String { CGImageSourceCreateWithData(d as CFData, nil).flatMap(CGImageSourceGetType).flatMap { UTType($0 as String)?.preferredFilenameExtension } ?? "img" }
}

/// Video scelto da Foto, copiato in un file nostro.
struct PickedVideo: Transferable {
    var url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { r in
            let u = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "." + r.file.pathExtension)
            try FileManager.default.copyItem(at: r.file, to: u); return PickedVideo(url: u)
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var done: (Data?) -> Void
    func makeUIViewController(context: Context) -> UIImagePickerController { let c = UIImagePickerController(); c.sourceType = .camera; c.delegate = context.coordinator; return c }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Data?) -> Void
        init(done: @escaping (Data?) -> Void) { self.done = done }
        func imagePickerController(_ p: UIImagePickerController, didFinishPickingMediaWithInfo i: [UIImagePickerController.InfoKey: Any]) { done((i[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.92)) }
        func imagePickerControllerDidCancel(_ p: UIImagePickerController) { done(nil) }
    }
}
