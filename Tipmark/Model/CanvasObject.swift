import Foundation
import CoreGraphics

struct TextStyle: Codable, Equatable, Sendable {
    var size = 20.0
    var bold = false
    var italic = false
    var color: String?
    var background: String?
    /// 0 sinistra, 1 centro, 2 destra
    var alignment = 0
}

struct AudioClip: Codable, Equatable, Sendable {
    var blob: BlobID
    var start: Date
    var duration: Double
    var transcript = ""
}

struct LinkCard: Codable, Equatable, Sendable {
    var url: URL
    var title: String
    var detail = ""
    var image: BlobID?
}

enum ObjectKind: Codable, Equatable, Sendable {
    case image(BlobID)
    case text(String, TextStyle)
    case table([[String]])
    case link(LinkCard)
    case video(BlobID, poster: BlobID?)
    case latex(String, size: Double)
    case audio(AudioClip)
    /// Nastro di studio: copre finché non viene toccato.
    case tape(color: String, revealed: Bool)
    /// Nodo di mappa fatto di scrittura.
    case strokes(Set<UUID>)

    var blobs: [BlobID] {
        switch self {
        case .image(let b): [b]
        case .link(let l): [l.image].compactMap { $0 }
        case .video(let b, let p): [b] + [p].compactMap { $0 }
        case .audio(let a): [a.blob]
        default: []
        }
    }
}

struct MapNode: Codable, Equatable, Sendable {
    var parent: UUID?
    var collapsed = false
    /// Spostato a mano: la disposizione automatica lo lascia dov'è.
    var pinned = false
}

struct CanvasObject: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var layer: UUID
    var frame: CGRect
    var rotation = 0.0
    var kind: ObjectKind
    var node: MapNode?
}
