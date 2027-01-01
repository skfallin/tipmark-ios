import SwiftUI

private struct StateRow: View {
    let state: LinkHub.State
    var body: some View {
        switch state {
        case .working: HStack { ProgressView(); Text("Invio in corso…").padding(.leading, 6) }
        case .done(let t): Label { Text(t) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
        case .failed(let t): Label { Text(t) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
        }
    }
}

struct SendView: View {
    let s: NoteSession
    @Environment(AppModel.self) private var app
    var body: some View {
        let hub = app.links, id = s.id
        Panel(title: String(localized: "Invia a…")) {
            Form {
                Section {
                    if let v = hub.vault { Button("Esporta in «\(v)»", systemImage: "square.and.arrow.down.on.square") { hub.toObsidian(s) }.disabled(hub.obsidian[id] == .working) } else { NavigationLink("Collega Obsidian") { LinksSettings() } }
                    if let st = hub.obsidian[id] { StateRow(state: st) }
                } header: { Text("Obsidian") } footer: { Text("Un file di testo con le immagini accanto. Se in Obsidian lo hai modificato, il tuo resta e ne creo un altro.") }
            }
        }
    }
}

struct LinksSettings: View {
    @Environment(AppModel.self) private var app
    @State private var choosing = false
    @State private var problem: String?
    var body: some View {
        let hub = app.links
        Form {
            Section {
                if let v = hub.vault { LabeledContent("Cartella", value: v) }
                Button(hub.vault == nil ? "Scegli la cartella…" : "Cambia cartella…") { choosing = true }
                if hub.vault != nil { Button("Scollega", role: .destructive) { try? hub.choose(vault: nil) } }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
            } header: { Text("Obsidian") } footer: { Text("Scegli l'archivio di Obsidian o una sua cartella.") }
            Section {} footer: { Text("Tipmark scrive in Obsidian solo quando lo chiedi tu e non legge le tue note da lì. Anche una nota di una cartella bloccata, una volta esportata, si legge come le altre.") }
        }
        .navigationTitle("Collegamenti").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) {
            do { try hub.choose(vault: $0.get()); problem = nil } catch { problem = error.localizedDescription }
        }
    }
}
