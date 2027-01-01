import Foundation
import CoreGraphics

enum NoteLayout: String, Codable, CaseIterable, Sendable { case infinite, vertical, paged }

enum PaperStyle: String, Codable, CaseIterable, Sendable {
    case blank, lines, grid, dots, cornell, weekly, monthly, staff, tablature, calligraphy
}

struct Paper: Codable, Equatable, Sendable {
    var style = PaperStyle.blank
    var spacing = 32.0
    var color: String?
    var lineColor: String?
}

struct Page: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var size = CGSize(width: 794, height: 1123)
    /// Pagina del PDF originale.
    var pdfPage: Int?
}

struct NoteLayer: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var hidden = false
    var locked = false
    var drawing: BlobID?
}

struct Pin: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name = ""
    var color: String?
    var point: CGPoint
    var zoom: Double
}

struct ExportFrame: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name = ""
    var rect: CGRect
    /// larghezza / altezza; nil = libera.
    var ratio: Double?
}

struct Viewport: Codable, Equatable, Sendable { var center: CGPoint; var zoom: Double; var rotation: Double }

struct Flashcard: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var front: String
    var back: String
    var due = Date()
    var interval = 0
    var ease = 2.5
}

struct NoteContent: Codable, Equatable, Sendable {
    static let side: CGFloat = 100_000
    static let currentFormat = 1
    var format = NoteContent.currentFormat
    var layout: NoteLayout
    var paper = Paper()
    var pages: [Page] = []
    var layers: [NoteLayer]
    var activeLayer: UUID
    /// Dal basso verso l'alto.
    var objects: [CanvasObject] = []
    var pins: [Pin] = []
    var frames: [ExportFrame] = []
    var cards: [Flashcard] = []
    var blocks: [Block] = []
    var viewport: Viewport?

    init(layout: NoteLayout = .infinite, paper: Paper = Paper(), blocks: [Block] = []) {
        let first = NoteLayer(name: String(localized: "Livello 1"))
        self.layout = layout; self.paper = paper; self.blocks = blocks
        layers = [first]; activeLayer = first.id
        if layout == .paged { pages = [Page()] }
    }

    var blobs: Set<BlobID> {
        Set(layers.compactMap(\.drawing)).union(objects.flatMap(\.kind.blobs)).union(blocks.compactMap(\.blob))
    }
}
