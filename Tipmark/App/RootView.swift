import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var phase
    @State private var password = ""
    @State private var columns = NavigationSplitViewVisibility.automatic
    @State private var compact = NavigationSplitViewColumn.detail
    /// Dentro una nota o un documento, non in una cartella.
    private var inside: Bool { app.path.last.map { app.library.items[$0]?.kind != .folder } ?? false }
    var body: some View {
        @Bindable var app = app
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compact) {
            Sidebar()
        } detail: {
            NavigationStack(path: $app.path) {
                Group { if app.place == .search { SearchView() } else if app.place == .review { ReviewPlace() } else if case .folder(let f) = app.place { LockGate(id: f) { PlaceView(place: .folder(f)) } } else { PlaceView(place: app.place ?? .all) } }
                    .navigationDestination(for: UUID.self) { id in LockGate(id: id) { ItemScreen(id: id) } }
            }
        }
        .onChange(of: inside) { _, note in columns = note ? .detailOnly : .automatic }
        // Riaprendo il Duo la barra laterale torna da sola: la si richiude a passaggio finito.
        .onChange(of: width) { if inside { Task { try? await Task.sleep(for: .milliseconds(50)); columns = .automatic; await Task.yield(); if inside { columns = .detailOnly } } } }
        .overlay(alignment: .bottom) { if app.canvas == nil && app.document == nil { TimerChip().padding(.bottom, 12) } }
        .sceneAccessory { if app.canvas != nil && !app.lock.sealed { ExternalNonInteractiveAccessory { PresenterScreen().ignoresSafeArea() } } }
        .sheet(item: $app.sheet) { s in
            switch s {
            case .edit(let id): ItemEditor(id: id)
            case .move(let id): MovePicker(id: id)
            case .newNote(let p): NewNote(parent: p)
            case .tools: ToolsPanel()
            case .font: FontCreatorView(root: app.library.root)
            case .settings: SettingsView()
            }
        }
        .alert("Qualcosa non è riuscito", isPresented: Binding(get: { app.error != nil }, set: { if !$0 { app.error = nil } })) { Button("OK") {} } message: { Text(app.error ?? "") }
        .alert("PDF protetto", isPresented: Binding(get: { !app.closed.isEmpty && app.error == nil }, set: { _ in })) {
            SecureField("Password", text: $password)
            Button("Apri") { app.unlockPDF(password); password = "" }
            Button("Annulla", role: .cancel) { app.closed.removeFirst(); password = "" }
        } message: { Text("«\(app.closed.first?.name ?? "")» chiede una password. In Tipmark entra una copia senza password.") }
        // All'avvio la finestra che copre arriva un attimo dopo.
        .opacity(app.lock.sealed ? 0 : 1)
        .onAppear { app.lock.start() }
        .task { app.refreshIndex() }
        .onChange(of: app.library.items) { app.cloud.soon() }
        .onChange(of: phase) { _, p in
            if p == .active {
                // Avviata in sottofondo prima del primo sblocco, la libreria poteva non essere leggibile.
                if !app.library.unreadable.isEmpty { try? app.library.reload() }
                app.cloud.soon(); if !app.lock.sealed { finishInBackground { await app.dailyBackups() } }
            }
            if p == .background { finishInBackground { await app.refreshWidgets(); await app.cloud.now(); await app.refreshWidgets() } }
        }
        .onOpenURL { u in if u.isFileURL { app.receive(u) } else if let l = DeepLink(u) { app.follow(l) } }
        .onChange(of: app.lock.sealed) { _, on in if !on { app.resume(); finishInBackground { await app.dailyBackups() } } }
    }
}

/// Chiede al sistema qualche secondo in più per finire un lavoro mentre l'app si chiude.
@MainActor func finishInBackground(_ work: @escaping @MainActor () async -> Void) {
    var id = UIBackgroundTaskIdentifier.invalid
    let end = { @MainActor in if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
    id = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { end() } }
    Task { await work(); end() }
}

/// Ciò che si apre toccando un elemento.
struct ItemScreen: View {
    let id: UUID
    @Environment(AppModel.self) private var app
    var body: some View {
        switch app.library.items[id]?.kind {
        case .folder: PlaceView(place: .folder(id))
        case .note, .pdf: NoteScreen(id: id)
        case .file: FileScreen(id: id)
        case .document: DocumentScreen(id: id)
        case nil: ContentUnavailableView("Questo elemento non esiste più", systemImage: "questionmark.folder")
        }
    }
}
