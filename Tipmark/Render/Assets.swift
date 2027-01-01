import UIKit
import ImageIO
import PDFKit

/// Immagini ridotte alla dimensione che serve: l'originale resta su disco.
final class Assets: @unchecked Sendable {
    let package: Package
    private let cache = NSCache<NSString, UIImage>()
    init(package: Package) { self.package = package; cache.totalCostLimit = 200 << 20 }

    static let maxPixel = 4096
    /// Gradini di dimensione, così zoomare non ricrea l'immagine di continuo.
    static func step(_ px: CGFloat) -> Int { var s = 256; while CGFloat(s) < px && s < maxPixel { s *= 2 }; return s }

    func image(_ id: BlobID, maxPixel: Int = Assets.maxPixel) -> UIImage? {
        let key = "\(id)-\(maxPixel)" as NSString
        if let c = cache.object(forKey: key) { return c }
        guard let u = try? package.blobURL(id), let src = CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: min(maxPixel, Assets.maxPixel)] as CFDictionary) else { return nil }
        let im = UIImage(cgImage: cg)
        cache.setObject(im, forKey: key, cost: cg.bytesPerRow * cg.height)
        return im
    }
    /// Dimensioni in punti già raddrizzate, senza decodificare.
    static func size(of data: Data) -> CGSize? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat, w > 0, h > 0 else { return nil }
        return (p[kCGImagePropertyOrientation] as? Int ?? 1) > 4 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }
}
