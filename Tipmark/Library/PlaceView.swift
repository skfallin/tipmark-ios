import SwiftUI

enum SortOrder: String, CaseIterable { case date, name, kind
    var title: String { switch self { case .date: String(localized: "Data"); case .name: String(localized: "Nome"); case .kind: String(localized: "Tipo") } }
    func sort(_ l: [Item]) -> [Item] {
        l.sorted { a, b in
            if (a.kind == .folder) != (b.kind == .folder) { return a.kind == .folder }
            if self == .date { return a.modified > b.modified }
            if self == .kind, a.kind != b.kind { return a.kind.title < b.kind.title }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}
extension ItemKind {
    var title: String { switch self { case .folder: String(localized: "Cartella"); case .note: String(localized: "Nota"); case .pdf: String(localized: "PDF"); case .document: String(localized: "Documento"); case .file: String(localized: "File") } }
    var symbol: String { switch self { case .folder: "folder.fill"; case .note: "scribble.variable"; case .pdf: "doc.richtext"; case .document: "doc.text"; case .file: "doc" } }
}

struct PlaceView: View {
    let place: Place
    @Environment(AppModel.self) private var app
    @AppStorage("sort") private var sort = SortOrder.date
    @AppStorage("list") private var list = false
    @State private var importing = false
    @State private var emptying = false
    @State private var erasing: Item?

    private var items: [Item] {
        let l = app.library
        switch place {
        case .all: return sort.sort(l.children(of: nil))
        case .folder(let f): return sort.sort(l.children(of: f))
        case .recent: return Array(l.recent.prefix(40))
        case .favorites: return sort.sort(l.open.filter(\.favorite))
        case .tag(let t): return sort.sort(l.open.filter { $0.tags.contains(t) })
        case .trash: return l.trashed
        case .search, .review: return []
        }
    }
    private var parent: UUID? { if case .folder(let f) = place { f } else { nil } }
    private var title: String {
        switch place {
        case .all: String(localized: "Libreria"); case .recent: String(localized: "Recenti"); case .favorites: String(localized: "Preferiti"); case .tag(let t): "#" + t; case .trash: String(localized: "Cestino"); case .search: String(localized: "Cerca"); case .review: String(localized: "Ripasso")
        case .folder(let f): app.library.items[f]?.name ?? String(localized: "Cartella")
        }
    }
    var body: some View {
        let items = items
        Group {
            if list {
                List(items) { i in cell(i) { ItemRow(item: i) }.swipeActions { if place != .trash { Button("Cestina", systemImage: "trash", role: .destructive) { app.guarded([i.id], String(localized: "Cestina «\(app.lock.title(i))»")) { try app.library.trash(i.id) } } } } }.listStyle(.plain)
            } else {
                ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 16, alignment: .top)], spacing: 22) { ForEach(items) { i in cell(i) { ItemCard(item: i) } } }.padding() }
            }
        }
        .overlay { if items.isEmpty { empty } }
        .navigationTitle(title)
        .toolbar { bar(items) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            switch r { case .success(let u): Task { await app.importFiles(u, in: parent) }; case .failure(let e): app.error = e.localizedDescription }
        }
        .confirmationDialog("Svuotare il cestino? Non si potrà tornare indietro.", isPresented: $emptying, titleVisibility: .visible) {
            Button("Svuota cestino", role: .destructive) { let all = app.library.trashed.map(\.id); app.guarded(all, String(localized: "Svuota il cestino")) { for i in all { try app.library.deleteForever(i) } } }
        }
        .confirmationDialog("Eliminare «\(erasing.map(app.lock.title) ?? "")» per sempre?", isPresented: Binding(get: { erasing != nil }, set: { if !$0 { erasing = nil } }), titleVisibility: .visible) {
            Button("Elimina per sempre", role: .destructive) { if let i = erasing { app.guarded([i.id], String(localized: "Elimina «\(app.lock.title(i))»")) { try app.library.deleteForever(i.id) } } }
        }
    }
    @ViewBuilder private func cell(_ i: Item, @ViewBuilder _ label: () -> some View) -> some View {
        if place == .trash {
            Menu { trashActions(i) } label: { label() }.buttonStyle(.plain)
        } else {
            Button { app.path.append(i.id) } label: { label() }.buttonStyle(.plain).contextMenu { ItemActions(item: i) }
        }
    }
    @ViewBuilder private func trashActions(_ i: Item) -> some View {
        Button("Ripristina", systemImage: "arrow.uturn.backward") { app.guarded([i.id], String(localized: "Ripristina «\(app.lock.title(i))»")) { try app.library.restore(i.id) } }
        Button("Elimina per sempre", systemImage: "trash", role: .destructive) { erasing = i }
    }
    @ViewBuilder private var empty: some View {
        switch place {
        case .search, .review: EmptyView()
        case .trash: ContentUnavailableView("Cestino vuoto", systemImage: "trash", description: Text("Ciò che elimini resta qui 30 giorni."))
        case .favorites: ContentUnavailableView("Nessun preferito", systemImage: "star", description: Text("Tieni premuta una nota e scegli Preferito."))
        case .recent: ContentUnavailableView("Niente di recente", systemImage: "clock")
        case .tag: ContentUnavailableView("Nessuna nota con questo tag", systemImage: "number")
        case .all, .folder: ContentUnavailableView { Label("Ancora niente qui", systemImage: "scribble.variable") } actions: { Button("Nuova nota") { app.newNote(in: parent) }.buttonStyle(.borderedProminent) }
        }
    }
    @ToolbarContentBuilder private func bar(_ items: [Item]) -> some ToolbarContent {
        if place == .trash {
            ToolbarItem(placement: .topBarTrailing) { Button("Svuota") { emptying = true }.disabled(items.isEmpty) }
        } else {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Cerca", systemImage: "magnifyingglass") { app.place = .search }
                Menu("Vista", systemImage: "ellipsis") {
                    Picker("Vista", selection: $list) { Label("Griglia", systemImage: "square.grid.2x2").tag(false); Label("Elenco", systemImage: "list.bullet").tag(true) }.pickerStyle(.inline)
                    if place != .recent { Picker("Ordina per", selection: $sort) { ForEach(SortOrder.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.inline) }
                    Button("Strumenti", systemImage: "timer") { app.sheet = .tools }
                    Button("Il mio font", systemImage: "signature") { app.sheet = .font }
                    Button("Impostazioni", systemImage: "gearshape") { app.sheet = .settings }
                }
                Menu("Nuovo", systemImage: "plus") {
                    Button("Nota", systemImage: "scribble.variable") { app.newNote(in: parent) }
                    Button("Nota con altra carta…", systemImage: "squareshape.split.3x3") { app.sheet = .newNote(parent) }
                    Button("Documento di testo", systemImage: "doc.text") { app.newDocument(in: parent) }
                    Button("Cartella", systemImage: "folder.badge.plus") { app.newFolder(in: parent) }
                    Divider()
                    Button("Importa file", systemImage: "square.and.arrow.down") { importing = true }
                } primaryAction: { app.newNote(in: parent) }
            }
        }
    }
}

struct ItemActions: View {
    let item: Item
    @Environment(AppModel.self) private var app
    var body: some View {
        Button("Modifica", systemImage: "pencil") { act(String(localized: "Modifica")) { app.sheet = .edit(item.id) } }
        Button(item.favorite ? "Togli dai preferiti" : "Preferito", systemImage: item.favorite ? "star.slash" : "star") { act(String(localized: "Preferito")) { try app.library.update(item.id) { $0.favorite.toggle() } } }
        Button("Sposta", systemImage: "folder") { act(String(localized: "Sposta")) { app.sheet = .move(item.id) } }
        Button("Duplica", systemImage: "plus.square.on.square") { act(String(localized: "Duplica")) { try app.library.duplicate(item.id) } }
        if item.kind == .folder || item.locked { Button(item.locked ? "Togli il blocco" : "Blocca", systemImage: item.locked ? "lock.open" : "lock") { Task { await app.lock.toggle(item.id) } } }
        Divider()
        Button("Cestina", systemImage: "trash", role: .destructive) { act(String(localized: "Cestina")) { try app.library.trash(item.id) } }
    }
    private func act(_ what: String, _ f: @escaping () throws -> Void) { app.guarded([item.id], String(localized: "\(what) «\(app.lock.title(item))»"), f) }
}

struct ItemCard: View {
    let item: Item
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Thumb(item: item).aspectRatio(4 / 3, contentMode: .fit)
            HStack(spacing: 4) { Text(app.lock.title(item)).font(.subheadline.weight(.medium)).lineLimit(2); if item.favorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow).accessibilityLabel("Preferito") } }
            Text(item.kind == .folder ? item.kind.title : item.modified.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect).accessibilityElement(children: .combine).accessibilityValue(item.locked ? "Bloccata" : "")
    }
}
struct ItemRow: View {
    let item: Item
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 12) {
            Thumb(item: item).frame(width: 56, height: 44)
            VStack(alignment: .leading) { Text(app.lock.title(item)).lineLimit(1); Text("\(item.kind.title), \(item.modified.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary) }
            Spacer(); if item.favorite { Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityLabel("Preferito") }
        }.contentShape(.rect).accessibilityElement(children: .combine).accessibilityValue(item.locked ? "Bloccata" : "")
    }
}

struct Thumb: View {
    let item: Item
    @Environment(AppModel.self) private var app
    @State private var image: UIImage?
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10), drawn = item.kind != .folder && item.kind != .file
        ZStack {
            if item.kind == .folder { shape.fill((Color(hex: item.color) ?? .accentColor).opacity(0.14)) } else { shape.fill(.white) }
            if let image, !app.lock.isClosed(item.id) { Color.clear.overlay(alignment: .top) { Image(uiImage: image).resizable().scaledToFill() }.clipShape(shape) }
            else if !drawn { Image(systemName: item.icon ?? item.kind.symbol).font(.title).foregroundStyle(Color(hex: item.color) ?? .accentColor) }
        }
        .overlay { if item.kind != .folder { shape.strokeBorder(.separator) } }
        .overlay(alignment: .bottomTrailing) { if item.locked { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).padding(8) } }
        .accessibilityHidden(true)
        .task(id: [item.modified.timeIntervalSince1970, app.lock.isClosed(item.id) ? 0 : 1]) { if app.lock.isClosed(item.id) { image = nil }; if drawn, !app.lock.isClosed(item.id) { image = await Thumbs.image(item, package: app.library.package(item.id)) } }
    }
}
enum Thumbs {
    static let folder = URL.cachesDirectory.appending(path: "Miniature")
    /// Dalla cache se è più recente della nota, altrimenti la ridisegna.
    static func image(_ i: Item, package p: Package) async -> UIImage? {
        let u = folder.appending(path: i.id.uuidString + ".jpg")
        if let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d >= i.modified, let im = UIImage(contentsOfFile: u.path) { return im }
        guard let s = await Task.detached(priority: .utility, operation: { try? NoteSnapshot(package: p, item: i) }).value else { return nil }
        if i.kind == .document { return await keep(DocumentPreview.image(s.state.content.blocks, s.assets), u) }
        let w = s.wholeRect, page = s.state.content.layout == .infinite ? nil : s.pages.first, r = page ?? ((s.state.contentBounds?.isNull ?? true) ? CGRect(center: w.mid, size: CGSize(width: 800, height: 600)) : w)
        guard !Task.isCancelled, r.width > 0, let im = await NoteRenderer.image(s, rect: CGRect(x: r.minX, y: r.minY, width: r.width, height: min(r.height, r.width * 1.5)), scale: min(480 / r.width, 2)) else { return nil }
        return keep(im, u)
    }
    private static func keep(_ im: UIImage?, _ u: URL) -> UIImage? {
        guard let im else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let d = im.jpegData(compressionQuality: 0.8) { try? d.write(to: u, options: [.atomic, .completeFileProtection]) }
        return im
    }
}
