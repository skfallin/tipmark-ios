import UIKit
import PencilKit

enum CanvasMode: String { case ink, lasso, compass, laser, tape, frame }

/// Penna salvata tra i preferiti.
struct FavoritePen: Codable, Equatable, Identifiable {
    var id = UUID()
    var type: String, color: String, width: Double
    var spoken: String { [title, UIColor(hex: color)?.accessibilityName, String(localized: "\(Int(width)) pt")].compactMap { $0 }.joined(separator: ", ") }
    var tool: PKInkingTool? { PKInkingTool.InkType(rawValue: type).map { PKInkingTool($0, color: UIColor(hex: color) ?? .black, width: width) } }
}

/// La palette di sistema, con i nostri attrezzi al posto del lazo che prende solo i tratti.
@MainActor final class ToolPalette: NSObject, PKToolPickerObserver {
    let picker: PKToolPicker
    var changed: (() -> Void)?
    private static let prefix = (Bundle.main.bundleIdentifier ?? "") + ".tool."
    /// L'ultima penna o gomma usata: dal lazo si torna a quella.
    private var back: String?

    override init() {
        func custom(_ m: CanvasMode, _ name: String, _ symbol: String, color: UIColor? = nil, width: CGFloat? = nil) -> PKToolPickerItem {
            var c = PKToolPickerCustomItem.Configuration(identifier: Self.prefix + m.rawValue, name: name)
            c.allowsColorSelection = color != nil
            if let color { c.defaultColor = color }
            if let width { c.defaultWidth = width; c.widthVariants = [20: Self.dot(4), 32: Self.dot(8), 48: Self.dot(12)] }
            c.imageProvider = { item in Self.image(symbol, color == nil ? .label : item.color) }
            return PKToolPickerCustomItem(configuration: c)
        }
        var items: [PKToolPickerItem] = PKToolPicker.defaultToolItems.filter { !($0 is PKToolPickerLassoItem) }
        let at = items.firstIndex { $0 is PKToolPickerEraserItem }.map { $0 + 1 } ?? items.count
        items.insert(contentsOf: [custom(.lasso, String(localized: "Lazo"), "lasso"), custom(.tape, String(localized: "Nastro"), "rectangle.fill", color: UIColor(hex: "D9B13B")!, width: 32), custom(.compass, String(localized: "Compasso"), "circle.dashed"), custom(.laser, String(localized: "Laser"), "rays")], at: at)
        picker = PKToolPicker(toolItems: items)
        super.init()
        picker.stateAutosaveName = "tipmark"; picker.showsDrawingPolicyControls = false
        picker.addObserver(self); remember()
    }
    private static func dot(_ d: CGFloat) -> UIImage { UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { _ in UIColor.label.setFill(); UIBezierPath(ovalIn: CGRect(center: CGPoint(x: 12, y: 12), size: CGSize(width: d, height: d))).fill() }.withRenderingMode(.alwaysTemplate) }
    private static func image(_ symbol: String, _ c: UIColor) -> UIImage {
        let s = CGSize(width: 48, height: 90)
        return UIGraphicsImageRenderer(size: s).image { ctx in
            let body = UIBezierPath(roundedRect: CGRect(x: 6, y: 18, width: 36, height: 90), cornerRadius: 9)
            UIColor.secondarySystemBackground.setFill(); body.fill(); UIColor.separator.setStroke(); body.stroke()
            let i = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .medium))!.withTintColor(c, renderingMode: .alwaysOriginal)
            i.draw(in: ObjectRenderer.fit(i.size, in: CGRect(x: 11, y: 26, width: 26, height: 26)))
        }
    }
    var mode: CanvasMode {
        let id = picker.selectedToolItemIdentifier
        return id.hasPrefix(Self.prefix) ? CanvasMode(rawValue: String(id.dropFirst(Self.prefix.count))) ?? .ink : .ink
    }
    var tool: PKTool? { picker.selectedToolItem.tool }
    var custom: PKToolPickerCustomItem? { picker.selectedToolItem as? PKToolPickerCustomItem }
    func select(_ m: CanvasMode) {
        if m == .ink { if mode != .ink, let i = back ?? picker.toolItems.first(where: { $0 is PKToolPickerInkingItem })?.identifier { picker.selectedToolItemIdentifier = i } }
        else { picker.selectedToolItemIdentifier = Self.prefix + m.rawValue }
    }
    private func remember() { if mode == .ink { back = picker.selectedToolItemIdentifier } }
    func toolPickerSelectedToolItemDidChange(_ p: PKToolPicker) { remember(); changed?() }
    func toolPickerIsRulerActiveDidChange(_ p: PKToolPicker) { changed?() }

    // MARK: preferiti
    static var favorites: [FavoritePen] {
        get { UserDefaults.standard.data(forKey: "pens").flatMap { try? JSONDecoder().decode([FavoritePen].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "pens") }
    }
}

/// Tratti costruiti da codice con la penna scelta.
enum InkPen {
    /// Dimensione dei punti che PencilKit dà a questa penna (misurata: la larghezza visibile di penna e linea è 2·punti−4).
    static func size(_ t: PKInkingTool) -> CGFloat {
        switch t.inkType {
        case .monoline: t.width + 2
        case .pen, .fountainPen: t.width / 2 + 2
        default: t.width * 2 / 3
        }
    }
    /// Larghezza con cui quel tratto si vede (misurata). La stilografica cambia con la direzione: questa è quella a metà.
    static func seen(_ t: PKInkingTool) -> CGFloat {
        switch t.inkType {
        case .pen, .monoline: 2 * size(t) - 4
        case .fountainPen: t.width * 0.75
        default: t.width
        }
    }
    static func stroke(_ pts: [CGPoint], ink: PKInk, size: CGFloat, date: Date = .now) -> PKStroke {
        var time = 0.0
        let points = pts.enumerated().map { i, p -> PKStrokePoint in
            if i > 0 { time += Double(p.distance(pts[i - 1])) / 600 }
            return PKStrokePoint(location: p, timeOffset: time, size: CGSize(width: size, height: size), opacity: 1, force: 1, azimuth: .pi / 4, altitude: .pi / 3)
        }
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: date))
    }
}
