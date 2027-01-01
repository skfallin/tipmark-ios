import SwiftUI

struct FolderNode: Identifiable { var item: Item, children: [FolderNode]?; var id: UUID { item.id } }
extension Library {
    /// Le sottocartelle di una cartella chiusa non compaiono.
    func tree(_ parent: UUID? = nil, without: UUID? = nil, open: Set<UUID>) -> [FolderNode] {
        children(of: parent).filter { $0.kind == .folder && $0.id != without }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { let c = $0.locked && !open.contains($0.id) ? [] : tree($0.id, without: without, open: open); return FolderNode(item: $0, children: c.isEmpty ? nil : c) }
    }
}
struct FolderLabel: View {
    let item: Item
    var body: some View { Label { HStack { Text(item.name); if item.locked { Spacer(); Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Bloccata") } } } icon: { Image(systemName: item.icon ?? "folder.fill").foregroundStyle(Color(hex: item.color) ?? .accentColor) } }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        List(selection: $app.place) {
            Label("Cerca", systemImage: "magnifyingglass").tag(Place.search)
            Label("Libreria", systemImage: "books.vertical").tag(Place.all)
            Label("Recenti", systemImage: "clock").tag(Place.recent)
            Label("Preferiti", systemImage: "star").tag(Place.favorites)
            Label("Ripasso", systemImage: "rectangle.on.rectangle.angled").badge(app.dueCards).tag(Place.review)
            Label("Cestino", systemImage: "trash").tag(Place.trash)
            Section("Cartelle") {
                OutlineGroup(app.library.tree(open: app.lock.opened), children: \.children) { n in FolderLabel(item: n.item).tag(Place.folder(n.id)).contextMenu { ItemActions(item: n.item) } }
            }
            if !app.library.allTags.isEmpty { Section("Tag") { ForEach(app.library.allTags, id: \.self) { Label($0, systemImage: "number").tag(Place.tag($0)) } } }
        }
        .navigationTitle("Tipmark")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Nuova cartella", systemImage: "folder.badge.plus") { app.newFolder(in: nil) } } }
    }
}
