import Testing
import Foundation
@testable import Tipmark

@MainActor struct LockTests {
    private func make(allow: Bool = true) throws -> (Library, AppLock, UserDefaults, Item, Item, Item, Item) {
        let l = try Library(root: tempDir()), d = UserDefaults(suiteName: "lucchetto-\(UUID())")!
        let out = try l.create(.folder, name: "Diario", in: nil), sub = try l.create(.folder, name: "Segreti", in: out.id)
        let n = try l.create(.note, name: "Nota nascosta", in: sub.id), free = try l.create(.note, name: "Nota libera", in: nil)
        try l.update(n.id) { $0.favorite = true; $0.tags = ["privato"] }
        try l.update(out.id) { $0.locked = true }
        let k = AppLock(library: l, defaults: d) { _ in if !allow { throw CancellationError() } }
        return (l, k, d, l.items[out.id]!, l.items[sub.id]!, l.items[n.id]!, free)
    }

    @Test func descendantsOfLockedFolderAreHidden() async throws {
        let (l, k, _, out, sub, n, free) = try make()
        #expect(Set(l.open.map(\.id)) == [free.id])            // recenti, preferiti, tag, widget, Siri
        #expect(l.allTags.isEmpty)
        #expect(Set(l.searchable.keys) == [free.id])
        #expect(await Deck.all(in: l).isEmpty)
        #expect(k.isClosed(n.id) && k.isClosed(sub.id) && k.isClosed(out.id) && !k.isClosed(free.id))
        #expect(l.tree(open: k.opened).first?.children == nil)  // niente sottocartelle in barra laterale
        #expect(k.title(n) != n.name && k.title(out) == "Diario")
        await k.open(n.id)
        #expect(!k.isClosed(n.id) && k.title(n) == n.name)
        #expect(l.tree(open: k.opened).first?.children?.count == 1)
        #expect(Set(l.searchable.keys) == [free.id])            // aperta o no, fuori dalla cartella non compare
    }
    @Test func changesAskWhenSomethingInsideIsClosed() async throws {
        var asked = 0
        let l = try Library(root: tempDir()), d = UserDefaults(suiteName: "lucchetto-\(UUID())")!
        let k = AppLock(library: l, defaults: d) { _ in asked += 1; throw CancellationError() }
        let out = try l.create(.folder, name: "Scuola", in: nil), sub = try l.create(.folder, name: "Diario", in: out.id), n = try l.create(.note, name: "N", in: sub.id)
        #expect(await k.allows([out.id], ""))
        #expect(asked == 0)
        try l.update(sub.id) { $0.locked = true }
        for i in [out, sub, n] { #expect(await !k.allows([i.id], "")) }
        #expect(asked == 3)
    }
    @Test func linksWaitForTheUnlock() async throws {
        UserDefaults.standard.set(true, forKey: "lucchetto"); defer { UserDefaults.standard.removeObject(forKey: "lucchetto") }
        let app = try AppModel(root: tempDir())
        #expect(app.lock.sealed)
        app.follow(.new)
        #expect(app.library.items.isEmpty)
        app.lock.giveUp(); #expect(app.lock.sealed)
    }
    @Test func refusedStaysClosed() async throws {
        let (l, k, d, out, _, n, _) = try make(allow: false)
        await k.open(n.id); #expect(k.isClosed(n.id))
        await k.toggle(out.id); #expect(l.items[out.id]!.locked)
        await k.set(enabled: true); #expect(!k.enabled && !d.bool(forKey: "lucchetto"))
    }
    @Test func leavingClosesAgain() async throws {
        let (_, k, _, _, _, n, free) = try make()
        await k.open(n.id)
        k.here = { [free.id] }; k.leave()
        #expect(!k.sealed && k.isClosed(n.id))                  // altrove: si richiude e basta
        await k.open(n.id)
        k.here = { [n.id] }; k.leave()
        #expect(k.sealed)                                       // dentro: schermo coperto, la nota resta aperta sotto
        await k.unseal(); #expect(!k.sealed && !k.isClosed(n.id))
        k.leave(); k.giveUp(); #expect(!k.sealed && k.isClosed(n.id))
    }
    @Test func leavingClosesTheSheetOfALockedItem() throws {
        let app = try AppModel(root: tempDir()), n = try app.library.create(.note, name: "Segreta", in: nil), free = try app.library.create(.note, name: "Libera", in: nil)
        try app.library.update(n.id) { $0.locked = true }
        app.sheet = .edit(n.id); app.lock.leave(); #expect(app.sheet == nil)
        app.sheet = .move(free.id); app.lock.leave(); #expect(app.sheet == .move(free.id))
    }
    @Test func wholeAppStartsSealed() async throws {
        let (l, k, d, _, _, _, _) = try make()
        await k.set(enabled: true); #expect(k.enabled && !k.sealed)
        let again = AppLock(library: l, defaults: d) { _ in throw CancellationError() }
        #expect(again.sealed); await again.unseal(); #expect(again.sealed)
        again.giveUp(); #expect(again.sealed)
    }
    /// Una nota cestinata non perde il blocco se la sua cartella sparisce.
    @Test func trashKeepsTheLock() throws {
        let (l, _, _, out, sub, n, _) = try make()
        try l.trash(n.id); try l.trash(out.id); try l.restore(n.id)
        #expect(l.items[n.id]!.parent == nil && l.isLocked(l.items[n.id]!))
        try l.move(n.id, to: sub.id); try l.update(n.id) { $0.locked = false }
        try l.trash(n.id); try l.deleteForever(out.id)
        #expect(l.isLocked(l.items[n.id]!))
    }
}
