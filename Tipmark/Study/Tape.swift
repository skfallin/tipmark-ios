import Foundation

/// I nastri coprono ciò che si vuole ricordare: un tocco ne scopre uno, da qui tutti insieme.
extension CanvasController {
    var tapes: (all: Int, revealed: Int) {
        session.content.objects.reduce((0, 0)) { n, o in if case .tape(_, let r) = o.kind { (n.0 + 1, n.1 + (r ? 1 : 0)) } else { n } }
    }
    func revealTapes(_ on: Bool) {
        session.quiet { n in for i in n.objects.indices { if case .tape(let c, _) = n.objects[i].kind { n.objects[i].kind = .tape(color: c, revealed: on) } } }
    }
}
