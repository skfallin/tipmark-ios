import SwiftUI

private struct StateRow: View {
    let state: LinkHub.State
    var body: some View {
        switch state {
        case .working: HStack { ProgressView(); Text("Invio in corso…").padding(.leading, 6) }
        case .done(let t): Label { Text(t) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
        case .failed(let t): Label { Text(t) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
        case .gone: Label { Text(LinkError.gone.localizedDescription) } icon: { Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange) }
        }
    }
}

struct SendView: View {
    let s: NoteSession
    @Environment(AppModel.self) private var app
    @State private var ready = LinkHub.hasNotion
    var body: some View {
        let hub = app.links, id = s.id, doc = s.item.kind == .document
        Panel(title: "Invia a…") {
            Form {
                Section {
                    if let l = s.item.notion, ready {
                        Button("Aggiorna la pagina", systemImage: "arrow.trianglehead.2.clockwise") { hub.toNotion(s) }.disabled(hub.notion[id] == .working)
                        if let u = URL(string: "https://www.notion.so/" + l.page.replacingOccurrences(of: "-", with: "")) { Link(destination: u) { Label("Apri in Notion", systemImage: "arrow.up.forward.app") } }
                    } else if ready, let p = hub.page {
                        Button("Crea una pagina in «\(p)»", systemImage: "paperplane") { hub.toNotion(s) }.disabled(hub.notion[id] == .working)
                    } else { NavigationLink("Collega Notion") { LinksSettings() } }
                    if let st = hub.notion[id] { StateRow(state: st) }
                    if hub.notion[id] == .gone, hub.page != nil { Button("Crea una nuova pagina", systemImage: "plus") { hub.toNotion(s, anew: true) } }
                } header: { Text("Notion") } footer: {
                    Text((doc ? "Invio il testo e le immagini del documento." : "Invio l'immagine della nota e il testo riconosciuto.") + " Quando aggiorni sostituisco solo ciò che ho scritto io: quello che aggiungi tu alla pagina resta.")
                }
                Section {
                    if let v = hub.vault { Button("Esporta in «\(v)»", systemImage: "square.and.arrow.down.on.square") { hub.toObsidian(s) }.disabled(hub.obsidian[id] == .working) } else { NavigationLink("Collega Obsidian") { LinksSettings() } }
                    if let st = hub.obsidian[id] { StateRow(state: st) }
                } header: { Text("Obsidian") } footer: { Text("Un file di testo con le immagini accanto. Se in Obsidian lo hai modificato, il tuo resta e ne creo un altro.") }
            }.onAppear { ready = LinkHub.hasNotion }
        }
    }
}

struct TaskView: View {
    @State var text: String
    @State private var ready = LinkHub.hasTodoist
    @State private var state: LinkHub.State?
    @State private var made: URL?
    var body: some View {
        Panel(title: "Attività in Todoist") {
            Form {
                if ready {
                    Section { TextField("Che cosa devi fare?", text: $text, axis: .vertical).lineLimit(3...10).disabled(made != nil) } footer: { Text("La prima riga è il titolo, il resto va nella descrizione. L'attività arriva nella Posta in arrivo di Todoist.") }
                    Section {
                        if made == nil { Button("Crea attività", systemImage: "checkmark.circle", action: send).disabled(state == .working || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                        if let state { StateRow(state: state) }
                        if let made { Link(destination: made) { Label("Apri in Todoist", systemImage: "arrow.up.forward.app") } }
                    }
                } else { NavigationLink("Collega Todoist") { LinksSettings() } }
            }.onAppear { ready = LinkHub.hasTodoist }
        }.interactiveDismissDisabled(state == .working)
    }
    private func send() {
        state = .working
        finishInBackground { do { made = try await Todoist(token: Keychain.get("todoist") ?? "").add(text); state = .done("Attività creata") } catch { state = .failed(error.localizedDescription) } }
    }
}

struct LinksSettings: View {
    @Environment(AppModel.self) private var app
    @State private var notion = LinkHub.hasNotion
    @State private var choosing = false
    @State private var problem: String?
    var body: some View {
        let hub = app.links
        Form {
            Section {
                KeyRows(account: "notion", has: $notion) { _ = try await Notion(token: $0).pages("") }
                if notion { NavigationLink { PagePicker() } label: { LabeledContent("Pagina di destinazione", value: hub.page ?? "Scegli") } }
                if let u = URL(string: "https://www.notion.so/profile/integrations") { Link("Crea la chiave in Notion", destination: u) }
            } header: { Text("Notion") } footer: { Text("Crea un'integrazione interna, copia qui la sua chiave e poi, nella pagina di Notion dove vuoi le note, aggiungila da ••• e Connessioni. La chiave resta nel portachiavi di questo iPhone.") }
            Section {
                KeyRows(account: "todoist", has: .constant(false)) { try await Todoist(token: $0).check() }
                if let u = URL(string: "https://app.todoist.com/app/settings/integrations/developer") { Link("Trova la chiave in Todoist", destination: u) }
            } header: { Text("Todoist") } footer: { Text("Per creare un'attività seleziona qualcosa in una nota o in un documento. La chiave resta nel portachiavi di questo iPhone.") }
            Section {
                if let v = hub.vault { LabeledContent("Cartella", value: v) }
                Button(hub.vault == nil ? "Scegli la cartella…" : "Cambia cartella…") { choosing = true }
                if hub.vault != nil { Button("Scollega", role: .destructive) { try? hub.choose(vault: nil) } }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            } header: { Text("Obsidian") } footer: { Text("Scegli l'archivio di Obsidian o una sua cartella.") }
            Section {} footer: { Text("Tipmark scrive verso queste app solo quando lo chiedi tu e non legge le tue note da lì. Anche una nota di una cartella bloccata, una volta inviata, si legge come le altre.") }
        }
        .navigationTitle("Collegamenti").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) {
            do { try hub.choose(vault: $0.get()); problem = nil } catch { problem = error.localizedDescription }
        }
    }
}

private struct KeyRows: View {
    let account: String
    @Binding var has: Bool
    let check: (String) async throws -> Void
    @State private var saved = false
    @State private var key = ""
    @State private var state: LinkHub.State?
    var body: some View {
        Group {
            if saved {
                LabeledContent("Chiave") { Button("Togli", role: .destructive) { store(nil) } }
                Button { test() } label: { HStack { Text("Prova il collegamento"); if state == .working { Spacer(); ProgressView() } } }.disabled(state == .working)
            } else {
                SecureField("Chiave", text: $key).onSubmit { store(key) }.autocorrectionDisabled().textInputAutocapitalization(.never)
                if !key.isEmpty { Button("Salva la chiave") { store(key) } }
            }
            if let state, state != .working { StateRow(state: state) }
        }.onAppear(perform: refresh)
    }
    private func refresh() { saved = Keychain.has(account); has = saved }
    private func store(_ k: String?) { do { try Keychain.set(k, for: account); key = ""; state = nil; refresh() } catch { state = .failed(error.localizedDescription) } }
    private func test() {
        state = .working
        Task { do { try await check(Keychain.get(account) ?? ""); state = .done("Funziona") } catch { state = .failed(error.localizedDescription) } }
    }
}

private struct PagePicker: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var found: [(id: String, title: String)]?
    @State private var problem: String?
    var body: some View {
        List {
            TextField("Cerca una pagina", text: $query).autocorrectionDisabled()
            if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) } else if let found {
                if found.isEmpty { Text("Nessuna pagina. In Notion apri la pagina che vuoi usare, tocca •••, poi Connessioni, e aggiungi la tua integrazione.").foregroundStyle(.secondary) }
                ForEach(found, id: \.id) { p in Button(p.title) { app.links.choose(page: p.id, title: p.title); dismiss() }.foregroundStyle(.primary) }
            } else { ProgressView() }
        }
        .navigationTitle("Pagina di destinazione").navigationBarTitleDisplayMode(.inline)
        .task(id: query) {
            do {
                try await Task.sleep(for: .milliseconds(query.isEmpty ? 0 : 400))
                let l = try await Notion(token: Keychain.get("notion") ?? "").pages(query)
                try Task.checkCancellation(); found = l; problem = nil
            } catch is CancellationError {} catch { problem = error.localizedDescription }
        }
    }
}
