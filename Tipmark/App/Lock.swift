import SwiftUI
import LocalAuthentication

/// Blocco con Face ID, Touch ID o codice: per tutta l'app o per singole cartelle. Blocca l'accesso, non cifra.
@MainActor @Observable final class AppLock {
    /// L'app chiede di sbloccare a ogni apertura.
    private(set) var enabled: Bool
    /// Schermo coperto finché non si sblocca. Sotto resta tutto com'era, bozze comprese.
    private(set) var sealed: Bool
    /// Elementi bloccati già sbloccati in questa visita.
    private(set) var opened: Set<UUID> = []
    var failure: String?
    /// Dove si trova chi usa l'app: cartella scelta ed elementi aperti.
    @ObservationIgnored var here: () -> [UUID] = { [] }
    @ObservationIgnored var leaveHere: () -> Void = {}
    @ObservationIgnored var changed: () -> Void = {}
    /// Dopo essere usciti: ciò che riguarda un elemento richiuso non resta aperto.
    @ObservationIgnored var left: () -> Void = {}
    @ObservationIgnored private var asking = false
    @ObservationIgnored private var prompt = true
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private weak var before: UIWindow?
    private let library: Library
    private let defaults: UserDefaults
    private let ask: (String) async throws -> Void

    init(library: Library, defaults: UserDefaults = .standard, ask: @escaping (String) async throws -> Void = AppLock.system) {
        self.library = library; self.defaults = defaults; self.ask = ask
        let on = defaults.bool(forKey: "lucchetto")
        enabled = on; sealed = on
    }

    // MARK: cartelle
    private func locks(on id: UUID) -> [UUID] { ([library.items[id]].compactMap { $0 } + library.ancestors(of: id)).filter(\.locked).map(\.id) }
    func isClosed(_ id: UUID) -> Bool { !opened.isSuperset(of: locks(on: id)) }
    /// Il nome di ciò che sta dentro una cartella chiusa non si mostra; quello della cartella sì.
    func title(_ i: Item) -> String { i.kind != .folder && i.locked && isClosed(i.id) || library.ancestors(of: i.id).contains { isClosed($0.id) } ? String(localized: "Elemento bloccato") : i.name }
    func open(_ id: UUID) async { if await granted(String(localized: "Sblocca «\(library.items[id].map(title) ?? "")»")) { opened.formUnion(locks(on: id)) } }
    /// Per ciò che cambia, sposta, elimina o copia fuori: chiede solo se in mezzo c'è qualcosa di chiuso, sottocartelle comprese.
    func allows(_ ids: [UUID], _ why: String) async -> Bool {
        guard ids.contains(where: { isClosed($0) || library.descendants(of: $0).contains { isClosed($0.id) } }) else { return true }
        return await granted(why)
    }
    func toggle(_ id: UUID) async {
        guard let i = library.items[id], await granted(i.locked ? String(localized: "Togli il blocco") : String(localized: "Blocca «\(title(i))»")) else { return }
        do { try library.update(id) { $0.locked.toggle() } } catch { failure = error.localizedDescription }
        opened.remove(id); changed()
    }

    // MARK: tutta l'app
    func set(enabled on: Bool) async {
        guard await granted(on ? String(localized: "Attiva il blocco di Tipmark") : String(localized: "Togli il blocco di Tipmark")) else { return }
        enabled = on; defaults.set(on, forKey: "lucchetto"); changed()
    }
    private var exposed: Bool { enabled || here().contains { !locks(on: $0).isEmpty && !isClosed($0) } }
    /// L'app va in sottofondo.
    func leave() {
        if exposed { sealed = true; prompt = true; opened.formIntersection(here().flatMap(locks)) } else { opened = [] }
        left()
    }
    func unseal() async {
        prompt = false
        if await granted(String(localized: "Apri Tipmark")) { sealed = false; cover(false) }
    }
    /// Rinuncia a riaprire la cartella e torna alla libreria. Con l'app intera bloccata non si può.
    func giveUp() { guard !enabled else { return }; leaveHere(); opened = []; sealed = false; cover(false) }

    private func granted(_ why: String) async -> Bool {
        guard !asking else { return false }
        asking = true; defer { asking = false }
        do { try await ask(why); return true } catch is CancellationError { return false } catch { failure = error.localizedDescription; return false }
    }
    static func system(_ why: String) async throws {
        let c = LAContext()
        do { try await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why) }
        catch let e as LAError {
            switch e.code {
            case .userCancel, .appCancel, .systemCancel, .notInteractive: throw CancellationError()
            case .passcodeNotSet: throw Problem.noPasscode
            default: throw Problem.failed
            }
        }
    }
    enum Problem: LocalizedError { case noPasscode, failed
        var errorDescription: String? { self == .noPasscode ? String(localized: "Il telefono non ha un codice di blocco. Impostalo dalle Impostazioni dell'iPhone, poi riprova.") : String(localized: "Non è stato possibile sbloccare. Riprova.") } }
    /// Come si sblocca questo telefono.
    static let method: (name: String, symbol: String) = {
        let c = LAContext(); _ = c.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        switch c.biometryType { case .faceID: return (String(localized: "Face ID"), "faceid"); case .touchID: return (String(localized: "Touch ID"), "touchid"); default: return (String(localized: "codice"), "lock") }
    }()

    // MARK: schermo coperto
    /// Segue l'app che esce e rientra. Le notifiche arrivano prima della foto per il selettore delle app.
    func start() {
        guard window == nil, !started else { return }
        started = true
        let c = NotificationCenter.default
        func on(_ n: Notification.Name, _ f: @escaping @MainActor () -> Void) { c.addObserver(forName: n, object: nil, queue: nil) { _ in MainActor.assumeIsolated(f) } }
        on(UIApplication.willResignActiveNotification) { [weak self] in if let self, !asking, exposed || sealed { cover(true) } }
        on(UIApplication.didEnterBackgroundNotification) { [weak self] in if let self { leave(); if sealed { cover(true) } } }
        on(UIApplication.didBecomeActiveNotification) { [weak self] in self?.back() }
        if sealed { cover(true) }
        if UIApplication.shared.applicationState == .active { back() }
    }
    @ObservationIgnored private var started = false
    private func back() {
        guard sealed else { return cover(false) }
        window?.makeKey()
        if prompt { Task { await unseal() } }
    }
    /// Una finestra sopra tutto, pannelli compresi.
    private func cover(_ on: Bool) {
        if on {
            guard window == nil, let s = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.session.role == .windowApplication }) else { return }
            before = s.keyWindow
            let w = UIWindow(windowScene: s)
            w.windowLevel = .alert + 1; w.accessibilityViewIsModal = true
            w.rootViewController = UIHostingController(rootView: SealedScreen(lock: self)); w.isHidden = false; window = w
        } else if let w = window { w.isHidden = true; window = nil; before?.makeKey() }
    }
}

extension Library {
    /// Ciò che può comparire fuori dalla sua cartella: niente cestino e niente bloccati.
    var open: [Item] { alive.filter { !isLocked($0) } }
}

private struct SealedScreen: View {
    let lock: AppLock
    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            if lock.sealed {
                LockedView(title: lock.enabled ? String(localized: "Tipmark è bloccata") : String(localized: "Cartella bloccata"), failure: lock.failure) { await lock.unseal() } other: {
                    if !lock.enabled { Button("Torna alla libreria") { lock.giveUp() } }
                }
            } else { Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary).accessibilityLabel("Contenuto nascosto") }
        }
    }
}
struct LockedView<Other: View>: View {
    let title: String
    var failure: String?
    let unlock: () async -> Void
    @ViewBuilder var other: Other
    var body: some View {
        ContentUnavailableView { Label(title, systemImage: "lock.fill") } description: { if let failure { Text(failure) } } actions: {
            Button("Sblocca", systemImage: AppLock.method.symbol) { Task { await unlock() } }.buttonStyle(.borderedProminent)
            other
        }
    }
}
/// Mostra il contenuto solo se l'elemento e le cartelle che lo contengono sono sbloccati.
struct LockGate<Content: View>: View {
    let id: UUID
    @ViewBuilder var content: Content
    @Environment(AppModel.self) private var app
    var body: some View {
        if app.lock.isClosed(id) {
            LockedView(title: app.library.items[id].map { $0.kind == .folder ? String(localized: "«\(app.lock.title($0))» è bloccata") : app.lock.title($0) } ?? "", failure: app.lock.failure) { app.lock.failure = nil; await app.lock.open(id) } other: {}
                .navigationTitle("").task { if app.lock.here().contains(id) { await app.lock.open(id) } }
        } else { content }
    }
}
