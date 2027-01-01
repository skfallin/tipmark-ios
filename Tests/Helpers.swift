import UIKit
import PencilKit
@testable import Tipmark

func ink(_ pts: [CGPoint], color: UIColor = .red, width: CGFloat = 8, created: Date = .now) -> PKStroke {
    PKStroke(ink: PKInk(.monoline, color: color), path: PKStrokePath(controlPoints: pts.enumerated().map {
        PKStrokePoint(location: $1, timeOffset: Double($0) * 0.02, size: CGSize(width: width, height: width), opacity: 1, force: 1, azimuth: 0, altitude: 1.5)
    }, creationDate: created))
}
func hline(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 60, color: UIColor = .red) -> PKStroke { ink((0...6).map { CGPoint(x: x + w * CGFloat($0) / 6, y: y) }, color: color) }

/// Colore di un punto dell'immagine (origine in alto a sinistra), 0…1.
func pixel(_ im: UIImage, _ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double, a: Double) {
    var p = [UInt8](repeating: 0, count: 4)
    let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let g = im.cgImage!
    c.draw(g, in: CGRect(x: -x, y: y - g.height + 1, width: g.width, height: g.height))
    return (Double(p[0]) / 255, Double(p[1]) / 255, Double(p[2]) / 255, Double(p[3]) / 255)
}
func solid(_ c: UIColor, _ w: CGFloat = 40, _ h: CGFloat = 40) -> Data {
    let f = UIGraphicsImageRendererFormat(); f.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: f).pngData { c.setFill(); $0.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
}
@MainActor func session(_ c: NoteContent = NoteContent()) async throws -> NoteSession {
    let l = try Library(root: tempDir()), i = try l.create(.note, name: "n", in: nil, content: c)
    return try await NoteSession(library: l, id: i.id)
}
