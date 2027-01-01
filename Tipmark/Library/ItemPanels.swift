import SwiftUI
import QuickLook

/// Nome, colore, icona e tag di un elemento.
struct ItemEditor: View {
    let id: UUID
    @Environment(AppModel.self) private var app
    @State private var name = ""
    @State private var tag = ""
    private static let icons = [("folder.fill", String(localized: "Cartella")), ("star.fill", String(localized: "Stella")), ("heart.fill", String(localized: "Cuore")), ("book.fill", String(localized: "Libro")), ("graduationcap.fill", String(localized: "Scuola")), ("briefcase.fill", String(localized: "Lavoro")), ("hammer.fill", String(localized: "Martello")), ("paintbrush.fill", String(localized: "Pennello")), ("lightbulb.fill", String(localized: "Idea")), ("camera.fill", String(localized: "Fotocamera")), ("music.note", String(localized: "Musica")), ("airplane", String(localized: "Aereo")), ("house.fill", String(localized: "Casa")), ("cart.fill", String(localized: "Carrello")), ("leaf.fill", String(localized: "Foglia")), ("flag.fill", String(localized: "Bandiera")), ("bolt.fill", String(localized: "Fulmine")), ("gamecontroller.fill", String(localized: "Giochi")), ("dumbbell.fill", String(localized: "Palestra")), ("fork.knife", String(localized: "Cibo"))]
    var body: some View {
        if let i = app.library.items[id] {
            Panel(title: i.kind.title) {
                Form {
                    TextField("Nome", text: $name).onSubmit(rename)
                    Section("Colore") { ColorRow(colors: Palette.colors, selected: i.color, none: String(localized: "Senza colore")) { c in edit { $0.color = c } } }
                    if i.kind == .folder {
                        Section("Icona") {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))]) {
                                ForEach(Self.icons, id: \.0) { s, name in
                                    let on = (i.icon ?? "folder.fill") == s
                                    Button(name, systemImage: s) { edit { $0.icon = s } }.labelStyle(.iconOnly).frame(width: 44, height: 44).background(on ? AnyShapeStyle(.tint.opacity(0.2)) : AnyShapeStyle(.clear), in: .circle).accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                    Section("Tag") {
                        ForEach(Array(Set(app.library.allTags + i.tags)).sorted(), id: \.self) { t in
                            let on = i.tags.contains(t)
                            Button { edit { if on { $0.tags.removeAll { $0 == t } } else { $0.tags.append(t) } } } label: { HStack { Text(t).foregroundStyle(.primary); Spacer(); if on { Image(systemName: "checkmark") } } }.accessibilityAddTraits(on ? .isSelected : [])
                        }
                        TextField("Nuovo tag", text: $tag).onSubmit(addTag)
                    }
                }
            }
            .onAppear { name = i.name }
            .onDisappear { rename(); addTag() }
        }
    }
    private func edit(_ f: (inout Item) -> Void) { app.attempt { try app.library.update(id, f) } }
    private func rename() { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty, n != app.library.items[id]?.name { app.attempt { try app.library.rename(id, n) } } }
    private func addTag() { let t = tag.trimmingCharacters(in: CharacterSet(charactersIn: "# ")); tag = ""; if !t.isEmpty { edit { if !$0.tags.contains(t) { $0.tags.append(t) } } } }
}

struct MovePicker: View {
    let id: UUID
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Panel(title: String(localized: "Sposta in")) {
            List {
                Button { go(nil) } label: { Label("Libreria", systemImage: "books.vertical") }
                OutlineGroup(app.library.tree(without: id, open: app.lock.opened), children: \.children) { n in Button { go(n.id) } label: { FolderLabel(item: n.item) } }
            }.foregroundStyle(.primary)
        }
    }
    private func go(_ f: UUID?) { app.attempt { try app.library.move(id, to: f) }; app.lock.changed(); dismiss() }
}

struct NewNote: View {
    let parent: UUID?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var layout = NoteLayout.infinite
    @State private var paper = Paper()
    var body: some View {
        NavigationStack {
            Form {
                TextField("Nome (facoltativo)", text: $name)
                Picker("Spazio", selection: $layout) { Text("Infinita").tag(NoteLayout.infinite); Text("Verticale").tag(NoteLayout.vertical); Text("A pagine").tag(NoteLayout.paged) }.pickerStyle(.segmented)
                PaperForm(paper: $paper, styles: PaperStyle.allCases.filter { layout != .infinite || !$0.needsPage })
            }
            .onChange(of: layout) { if layout == .infinite, paper.style.needsPage { paper.style = .blank } }
            .navigationTitle("Nuova nota").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Crea") { dismiss(); app.newNote(name, layout: layout, paper: paper, in: parent) } }
            }
        }
    }
}

/// File generici: li mostra il sistema.
struct FileScreen: View {
    let id: UUID
    @Environment(AppModel.self) private var app
    @State private var url: URL?
    @State private var problem: String?
    var body: some View {
        Group {
            if let url { FilePreview(url: url).ignoresSafeArea(edges: .bottom) } else if let problem { ContentUnavailableView("File non apribile", systemImage: "exclamationmark.triangle", description: Text(problem)) } else { ProgressView() }
        }
        .navigationTitle(app.library.items[id]?.name ?? "").navigationBarTitleDisplayMode(.inline)
        .toolbar { if let url { ToolbarItem(placement: .topBarTrailing) { ShareLink(item: url) } } }
        .task(id: id) {
            guard let i = app.library.items[id], let b = i.original else { problem = String(localized: "Manca il file originale."); return }
            do { url = try Exporter.temp(try app.library.package(id).data(b), name: i.name, ext: (b as NSString).pathExtension) } catch { problem = error.localizedDescription }
        }
    }
}
private struct FilePreview: UIViewControllerRepresentable {
    let url: URL
    final class Source: NSObject, QLPreviewControllerDataSource {
        let url: URL; init(_ u: URL) { url = u }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
    }
    func makeCoordinator() -> Source { Source(url) }
    func makeUIViewController(context: Context) -> QLPreviewController { let c = QLPreviewController(); c.dataSource = context.coordinator; return c }
    func updateUIViewController(_ c: QLPreviewController, context: Context) {}
}
