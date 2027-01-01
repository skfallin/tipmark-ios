import SwiftUI

/// Righe di colori con un nome leggibile da VoiceOver.
struct ColorRow: View {
    var colors: [(name: String, hex: String)], selected: String?, none: String?
    var pick: (String?) -> Void
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if let none { dot(nil, none) }
                ForEach(colors, id: \.hex) { dot($0.hex, $0.name) }
            }
        }
    }
    private func dot(_ hex: String?, _ name: String) -> some View {
        Button { pick(hex) } label: {
            ZStack {
                if let c = Color(hex: hex) { Circle().fill(c).overlay(Circle().strokeBorder(.separator)) } else { Image(systemName: "circle.slash").resizable().foregroundStyle(.secondary) }
                if selected == hex { Circle().strokeBorder(.tint, lineWidth: 3).padding(-5) }
            }.frame(width: 28, height: 28).frame(width: 44, height: 44).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(selected == hex ? .isSelected : [])
    }
}

/// Cornice comune dei pannelli: titolo e pulsante per chiudere.
struct Panel<C: View>: View {
    var title: String
    @ViewBuilder var content: C
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fine", systemImage: "checkmark") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}

// MARK: puntine
struct PinEditor: View {
    let c: CanvasController, id: UUID
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        if let i = c.session.content.pins.firstIndex(where: { $0.id == id }) {
            let p = c.session.content.pins[i]
            Panel(title: String(localized: "Puntina")) {
                Form {
                    TextField("Nome (facoltativo)", text: Binding(get: { p.name }, set: { v in edit { $0.name = v } }))
                    ColorRow(colors: Palette.colors, selected: p.color, none: String(localized: "Senza colore")) { v in edit { $0.color = v } }
                    Button("Elimina puntina", systemImage: "trash", role: .destructive) { dismiss(); c.session.edit(String(localized: "Elimina puntina")) { $0.content.pins.removeAll { $0.id == id } } }.tint(.red)
                }
            }.presentationDetents([.height(280), .medium])
        }
    }
    private func edit(_ f: (inout Pin) -> Void) { c.session.quiet { n in if let i = n.pins.firstIndex(where: { $0.id == id }) { f(&n.pins[i]) } } }
}

struct PinList: View {
    let c: CanvasController
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let pins = c.session.content.pins
        Panel(title: String(localized: "Puntine")) {
            List {
                ForEach(pins) { p in
                    Button { dismiss(); c.go(to: p) } label: {
                        Label { Text(p.name.isEmpty ? String(localized: "Senza nome") : p.name).foregroundStyle(p.name.isEmpty ? .secondary : .primary) } icon: { Image(systemName: "mappin.circle.fill").foregroundStyle(Color(hex: p.color) ?? .secondary) }
                    }.foregroundStyle(.primary)
                    .swipeActions(edge: .leading) { Button("Modifica", systemImage: "pencil") { c.sheet = .pin(p.id) } }
                }
                .onDelete { s in let ids = s.map { pins[$0].id }; c.session.edit(String(localized: "Elimina puntina")) { $0.content.pins.removeAll { ids.contains($0.id) } } }
                .onMove { a, b in c.session.quiet { $0.pins.move(fromOffsets: a, toOffset: b) } }
            }
            .overlay { if pins.isEmpty { ContentUnavailableView("Nessuna puntina", systemImage: "mappin", description: Text("Tieni premuto un dito sulla nota, oppure usa il pulsante qui sotto.")) } }
            .toolbar { ToolbarItem(placement: .bottomBar) { Button("Puntina qui", systemImage: "mappin.and.ellipse") { c.sheet = nil; c.addPin(at: c.stage.middle) }.disabled(c.session.readOnly) } }
        }
    }
}

// MARK: livelli
struct LayersPanel: View {
    let c: CanvasController
    @State private var renaming: UUID?
    @State private var name = ""
    @State private var deleting: UUID?
    var body: some View {
        let s = c.session, layers = Array(s.content.layers.reversed())
        Panel(title: String(localized: "Livelli")) {
            List {
                Section {
                    ForEach(layers) { l in row(l) }
                        .onMove { a, b in s.edit(String(localized: "Riordina livelli")) { n in var r = Array(n.content.layers.reversed()); r.move(fromOffsets: a, toOffset: b); n.content.layers = r.reversed() } }
                } footer: { Text("Il primo in elenco copre quelli sotto. Tocca un livello per lavorarci.") }
                if !c.selection.isEmpty {
                    Section("Sposta la selezione su") { ForEach(layers) { l in Button(l.name) { c.moveSelection(to: l.id) }.disabled(l.locked) } }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Nuovo livello", systemImage: "plus", action: add).disabled(s.readOnly) }
            }
            .alert("Rinomina livello", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Nome", text: $name)
                Button("Annulla", role: .cancel) {}
                Button("Rinomina") { if let id = renaming, !name.isEmpty { let n = name; change(id) { $0.name = n } } }
            }
            .confirmationDialog("Eliminare questo livello con tutto il suo contenuto?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Elimina livello", role: .destructive) { if let id = deleting { remove(id) } }
            }
        }
    }
    private func row(_ l: NoteLayer) -> some View {
        let active = c.session.content.activeLayer == l.id
        return HStack {
            Button { c.session.quiet { $0.activeLayer = l.id } } label: {
                HStack { Image(systemName: active ? "checkmark.circle.fill" : "circle").foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary)); Text(l.name).foregroundStyle(l.hidden ? .secondary : .primary); Spacer() }.contentShape(.rect)
            }.accessibilityAddTraits(active ? .isSelected : [])
            Button(l.locked ? "Sblocca \(l.name)" : "Blocca \(l.name)", systemImage: l.locked ? "lock.fill" : "lock.open") { change(l.id) { $0.locked.toggle() } }.foregroundStyle(l.locked ? .primary : .secondary).frame(minWidth: 44, minHeight: 44)
            Button(l.hidden ? "Mostra \(l.name)" : "Nascondi \(l.name)", systemImage: l.hidden ? "eye.slash" : "eye") { change(l.id) { $0.hidden.toggle() } }.foregroundStyle(l.hidden ? .secondary : .primary).frame(minWidth: 44, minHeight: 44)
        }
        .labelStyle(.iconOnly).buttonStyle(.plain).disabled(c.session.readOnly)
        .swipeActions {
            if c.session.content.layers.count > 1 { Button("Elimina", systemImage: "trash", role: .destructive) { deleting = l.id } }
            Button("Rinomina", systemImage: "pencil") { name = l.name; renaming = l.id }.tint(.accentColor)
        }
        .contextMenu {
            Button("Rinomina", systemImage: "pencil") { name = l.name; renaming = l.id }
            if c.session.content.layers.count > 1 { Button("Elimina", systemImage: "trash", role: .destructive) { deleting = l.id } }
        }
    }
    private func change(_ id: UUID, _ f: (inout NoteLayer) -> Void) { c.session.quiet { n in if let i = n.layers.firstIndex(where: { $0.id == id }) { f(&n.layers[i]) } } }
    private func add() {
        let used = Set(c.session.content.layers.map(\.name)); var n = c.session.content.layers.count + 1
        while used.contains(String(localized: "Livello \(n)")) { n += 1 }
        c.session.edit(String(localized: "Nuovo livello")) { s in
            let l = NoteLayer(name: String(localized: "Livello \(n)")), at = (s.content.layers.firstIndex { $0.id == s.content.activeLayer } ?? s.content.layers.count - 1) + 1
            s.content.layers.insert(l, at: at); s[l.id] = .init(); s.content.activeLayer = l.id
        }
    }
    private func remove(_ id: UUID) {
        c.session.edit(String(localized: "Elimina livello")) { s in
            guard s.content.layers.count > 1, let i = s.content.layers.firstIndex(where: { $0.id == id }) else { return }
            s.content.layers.remove(at: i); s.content.objects.removeAll { $0.layer == id }
            if s.content.activeLayer == id { s.content.activeLayer = s.content.layers[max(i - 1, 0)].id }
        }
    }
}

// MARK: carta e pagine
struct PaperForm: View {
    @Binding var paper: Paper
    var styles: [PaperStyle] = PaperStyle.allCases
    var body: some View {
        Section("Tipo") { Picker("Carta", selection: $paper.style) { ForEach(styles, id: \.self) { Text($0.title).tag($0) } } }
        if paper.style != .blank {
            Section("Passo") {
                Slider(value: $paper.spacing, in: 14...80, step: 2) { Text("Passo") } minimumValueLabel: { Image(systemName: "square.grid.4x3.fill") } maximumValueLabel: { Image(systemName: "square.grid.2x2") }
                    .accessibilityValue("\(Int(paper.spacing)) punti")
            }
            Section("Colore delle righe") { ColorRow(colors: Palette.colors, selected: paper.lineColor, none: String(localized: "Automatico")) { paper.lineColor = $0 } }
        }
        Section { ColorRow(colors: Palette.papers, selected: paper.color, none: String(localized: "Automatico")) { paper.color = $0 } } header: { Text("Colore della carta") } footer: { Text("Automatico segue l'aspetto chiaro o scuro del telefono.") }
    }
}
struct PaperPanel: View {
    let c: CanvasController
    var body: some View {
        let free = c.session.content.layout == .infinite
        Panel(title: String(localized: "Carta")) { Form { PaperForm(paper: Binding(get: { c.session.content.paper }, set: { p in c.session.quiet { $0.paper = p } }), styles: PaperStyle.allCases.filter { !free || !$0.needsPage }) } }
    }
}

struct PagesPanel: View {
    let c: CanvasController
    @State private var deleting: IndexSet?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let pages = c.session.content.pages
        Panel(title: String(localized: "Pagine")) {
            List {
                ForEach(Array(pages.enumerated()), id: \.element.id) { i, p in
                    Button { dismiss(); go(i) } label: {
                        HStack { PageThumb(session: c.session, index: i).frame(width: 60, height: 80); Text("Pagina \(i + 1)"); Spacer() }.contentShape(.rect)
                    }.buttonStyle(.plain)
                    .swipeActions(edge: .leading) { Button("Duplica", systemImage: "plus.square.on.square") { c.session.edit(String(localized: "Duplica pagina")) { PageLayout.duplicate(&$0, page: i) } } }
                    .contextMenu {
                        Button("Duplica", systemImage: "plus.square.on.square") { c.session.edit(String(localized: "Duplica pagina")) { PageLayout.duplicate(&$0, page: i) } }
                        Button("Aggiungi dopo", systemImage: "doc.badge.plus") { add(after: i) }
                        if pages.count > 1 { Button("Elimina", systemImage: "trash", role: .destructive) { deleting = [i] } }
                    }
                }
                .onMove { a, b in c.session.arrange(String(localized: "Riordina pagine")) { $0.move(fromOffsets: a, toOffset: b) } }
                .onDelete { if pages.count > 1 { deleting = $0 } }
            }
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Aggiungi pagina", systemImage: "plus") { add(after: pages.count - 1) }.disabled(c.session.readOnly) } }
            .confirmationDialog("Eliminare la pagina con ciò che contiene?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Elimina pagina", role: .destructive) { if let d = deleting { c.session.arrange(String(localized: "Elimina pagina")) { $0.remove(atOffsets: d) } } }
            }
        }
    }
    private func go(_ i: Int) { let r = c.stage.pages; if r.indices.contains(i) { c.stage.go(to: CGPoint(x: r[i].midX, y: r[i].minY + min(r[i].height, c.stage.visibleRect.height) / 2), zoom: c.stage.fitZoom, animated: true) } }
    private func add(after i: Int) {
        c.session.arrange(String(localized: "Aggiungi pagina")) { $0.insert(Page(size: $0.indices.contains(i) ? $0[i].size : Page().size), at: i + 1) }
    }
}
struct PageThumb: View {
    let session: NoteSession, index: Int
    @State private var image: UIImage?
    var body: some View {
        ZStack { Rectangle().fill(.white); if let image { Image(uiImage: image).resizable().scaledToFit() } }.clipShape(.rect(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.separator)).accessibilityHidden(true)
            .task(id: session.content.pages.indices.contains(index) ? session.content.pages[index].id : nil) {
                let s = session.snapshot
                if s.pages.indices.contains(index) { image = await NoteRenderer.image(s, rect: s.pages[index], scale: 180 / s.pages[index].width) }
            }
    }
}

// MARK: versioni
struct VersionsPanel: View {
    let s: NoteSession, done: () -> Void
    @State private var dates: [Date] = []
    @State private var loaded = false
    @State private var problem: String?
    var body: some View {
        Panel(title: String(localized: "Versioni")) {
            List(dates, id: \.self) { d in NavigationLink(d.formatted(date: .abbreviated, time: .shortened)) { VersionPreview(s: s, done: done, date: d) } }
                .overlay { if let problem { ContentUnavailableView("Versioni non leggibili", systemImage: "exclamationmark.triangle", description: Text(problem)) } else if loaded, dates.isEmpty { ContentUnavailableView("Ancora nessuna versione", systemImage: "clock.arrow.circlepath", description: Text("Se ne salva una ogni 5 minuti di lavoro e quando chiudi la nota.")) } }
                .task { try? await s.flush(); do { dates = try s.package.versions() } catch { problem = error.localizedDescription }; loaded = true }
        }
    }
}
struct VersionPreview: View {
    let s: NoteSession, done: () -> Void, date: Date
    @State private var blocks: [Block]?
    @State private var image: UIImage?
    @State private var problem: String?
    @State private var working = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Group {
            if let blocks { ScrollView { DocumentPreview(blocks: blocks, assets: s.assets).padding() } }
            else if let image { ScrollView { Image(uiImage: image).resizable().scaledToFit().background(.white).clipShape(.rect(cornerRadius: 8)).padding().accessibilityLabel("Anteprima della versione") } }
            else if let problem { ContentUnavailableView("Anteprima non disponibile", systemImage: "exclamationmark.triangle", description: Text(problem)) } else { ProgressView() }
        }
        .navigationTitle(date.formatted(date: .abbreviated, time: .shortened)).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .bottomBar) { Button("Ripristina questa versione") {
            working = true
            Task { do { try await s.restore(date); done() } catch { problem = error.localizedDescription; image = nil; blocks = nil }; working = false }
        }.buttonStyle(.borderedProminent).disabled(working || image == nil && blocks == nil || s.readOnly) } }
        .task {
            let p = s.package, a = s.assets, pdf = s.pdf
            do {
                let old = try await Task.detached { try NoteSession.load(p, version: date).state }.value
                if s.item.kind == .document { blocks = old.content.blocks; return }
                let snap = NoteSnapshot(state: old, assets: a, pdf: pdf), r = snap.wholeRect
                image = await NoteRenderer.image(snap, rect: CGRect(x: r.minX, y: r.minY, width: r.width, height: min(r.height, r.width * 4)), scale: min(1200 / r.width, 2))
            } catch { problem = error.localizedDescription }
        }
    }
}
