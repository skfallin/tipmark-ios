import SwiftUI

extension Source {
    var symbol: String { switch self { case .title: "textformat"; case .ink: "scribble"; case .text: "character.cursor.ibeam"; case .pdf: "doc.richtext"; case .ocr: "text.viewfinder"; case .audio: "waveform" } }
    var title: String { switch self { case .title: String(localized: "Titolo"); case .ink: String(localized: "Scrittura a mano"); case .text: String(localized: "Testo"); case .pdf: String(localized: "PDF"); case .ocr: String(localized: "Testo in un'immagine"); case .audio: String(localized: "Trascrizione") } }
}

struct SearchView: View {
    @Environment(AppModel.self) private var app
    @State private var hits: [Hit]?
    @State private var active = false
    var body: some View {
        @Bindable var app = app
        List {
            ForEach(groups, id: \.item.id) { g in
                Section {
                    ForEach(g.hits) { h in
                        Button { app.open(h, query: app.query) } label: {
                            Label { Text(marked(h.text)).lineLimit(3).foregroundStyle(Color.primary) } icon: { Image(systemName: h.source.symbol) }
                        }.accessibilityHint(h.source.title)
                    }
                } header: { Label(g.item.name, systemImage: g.item.kind.symbol) }
            }
        }
        .overlay { if let hits, hits.isEmpty { ContentUnavailableView.search(text: app.query) } else if hits == nil { ContentUnavailableView("Cerca in tutte le note", systemImage: "magnifyingglass", description: Text("Titoli, scrittura a mano, testo, PDF, foto e registrazioni.")) } }
        .navigationTitle("Cerca")
        .searchable(text: $app.query, isPresented: $active, prompt: "Parole o #tag")
        .autocorrectionDisabled()
        .task { try? await Task.sleep(for: .milliseconds(300)); active = true }
        .task(id: app.query) {
            guard !app.query.words.isEmpty else { hits = nil; return }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            do { let r = try await app.search(app.query); if !Task.isCancelled { hits = r } } catch { app.error = error.localizedDescription }
        }
    }
    private var groups: [(item: Item, hits: [Hit])] {
        Dictionary(grouping: hits ?? [], by: \.item).compactMap { k, v in app.library.items[k].flatMap { app.library.isLocked($0) ? nil : ($0, v) } }
            .sorted { a, b in
                let t = a.1.contains { $0.source == .title }, u = b.1.contains { $0.source == .title }
                return t != u ? t : a.0.modified > b.0.modified
            }
    }
    private func marked(_ t: String) -> AttributedString {
        var a = AttributedString(t)
        for w in app.query.words { if let r = a.range(of: w, options: [.caseInsensitive, .diacriticInsensitive]) { a[r].font = .body.bold(); a[r].backgroundColor = .yellow.opacity(0.35) } }
        return a
    }
}
