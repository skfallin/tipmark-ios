import UIKit
import SwiftUI

extension UIColor {
    convenience init?(hex: String?) {
        guard let h = hex?.trimmingCharacters(in: ["#"]), h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(red: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    var hex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        let c = [r, g, b].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", c[0], c[1], c[2])
    }
}
extension Color {
    init?(hex: String?) { guard let c = UIColor(hex: hex) else { return nil }; self.init(uiColor: c) }
    var hex: String { UIColor(self).hex }
}

enum Palette {
    /// Colori per cartelle, puntine, carte e nastri.
    static let colors: [(name: String, hex: String)] = [
        (String(localized: "Rosso"), "D9534A"), (String(localized: "Arancio"), "E08A3C"), (String(localized: "Giallo"), "D9B13B"), (String(localized: "Verde"), "4E9F6D"),
        (String(localized: "Azzurro"), "3F8FC4"), (String(localized: "Blu"), "4A63C9"), (String(localized: "Viola"), "8A5CC2"), (String(localized: "Rosa"), "CF6190"), (String(localized: "Grigio"), "7C828A"),
    ]
    static let papers: [(name: String, hex: String)] = [(String(localized: "Bianca"), "FFFFFF"), (String(localized: "Avorio"), "FBF6E9"), (String(localized: "Verde chiaro"), "EEF5EC"), (String(localized: "Grigia"), "EFF0F2"), (String(localized: "Gialla"), "FFF7CF"), (String(localized: "Scura"), "2A2B2E")]
}

extension CGRect {
    var mid: CGPoint { CGPoint(x: midX, y: midY) }
    init(center: CGPoint, size: CGSize) { self.init(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height) }
}
extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: CGPoint, k: CGFloat) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }
    func distance(_ p: CGPoint) -> CGFloat { hypot(x - p.x, y - p.y) }
}
