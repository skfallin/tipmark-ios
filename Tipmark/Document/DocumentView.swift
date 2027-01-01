import SwiftUI
import PhotosUI

struct DocumentScreen: View {
    let id: UUID
    @Environment(AppModel.self) private var app
    @State private var problem: String?
    var body: some View {
        Group {
            if let e = app.document, e.session.id == id { DocumentView(e: e).id(id) }
            else if let problem { ContentUnavailableView("Documento non apribile", systemImage: "exclamationmark.triangle", description: Text(problem)) }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: id) { do { try await app.open(id) } catch { problem = error.localizedDescription } }
        .navigationTitle(app.library.items[id]?.name ?? "").navigationBarTitleDisplayMode(.inline)
    }
}

struct DocumentView: View {
    @Bindable var e: DocEditor
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @State private var photos: [PhotosPickerItem] = []
    @State private var pickPhotos = false
    var body: some View {
        let blocks = e.blocks, numbers = Block.numbers(blocks)
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(blocks.enumerated()), id: \.element.id) { i, b in BlockRow(e: e, block: b, number: numbers[i], hint: blocks.count == 1).id(b.id) }
                    Color.clear.frame(height: 220).contentShape(.rect).onTapGesture { end() }.accessibilityHidden(true)
                }
                .frame(maxWidth: 720).padding(.horizontal, 20).padding(.top, 12).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: e.focus) { _, f in if let f { scroll.scrollTo(f.id) } }
            .onAppear { if let f = e.focus { scroll.scrollTo(f.id, anchor: .center) } }
        }
        .safeAreaInset(edge: .top) { VStack(spacing: 8) { TimerChip(); notice }.announces(e.session.error) }
        .safeAreaInset(edge: .bottom) { if e.editing != nil { BlockBar(e: e, pickPhotos: $pickPhotos).padding(.bottom, 8) } }
        .toolbar { tools }
        .sheet(item: $e.sheet) { s in
            switch s {
            case .table(let id): TableEditor(rows: rows(id)) { e.save(.table($0), in: id) }
            case .equation(let id): LatexEditor(text: e.block(id)?.text ?? "") { e.save(.equation, text: $0, in: id) }
            case .link: LinkEditor(note: String(localized: "Il link va sul testo selezionato, o al cursore.")) { e.addLink($0) }
            case .versions: VersionsPanel(s: e.session) { e.sheet = nil }
            case .cards(let t): CardsPanel(s: e.session, draft: t)
            case .send: SendView(s: e.session)
            case .ask:
                let s = e.session, part = e.selected
                AskView(hint: String(localized: "Il documento è vuoto"), load: { (part ?? s.content.blocks.map(\.plain).filter { !$0.isEmpty }.joined(separator: "\n"), nil) }, insert: s.readOnly ? nil : { e.insert(paragraphs: $0) }, addCards: s.readOnly ? nil : { new in s.edit(String(localized: "Flashcard")) { $0.content.cards += new } })
            case .export(let u): Panel(title: String(localized: "Esporta")) {
                List { ShareLink(item: u) { Label(u.lastPathComponent, systemImage: "square.and.arrow.up") } }
            }.presentationDetents([.medium])
            }
        }
        .photosPicker(isPresented: $pickPhotos, selection: $photos, maxSelectionCount: 10, matching: .images)
        .onChange(of: photos) { _, l in
            guard !l.isEmpty else { return }; photos = []
            e.session.hold { for p in l { do { if let d = try await p.loadTransferable(type: Data.self) { await e.insertImage(d) } } catch { e.session.error = error.localizedDescription } } }
        }
        .onChange(of: phase) { _, p in if p != .active { Task { let t = UIApplication.shared.beginBackgroundTask(); try? await e.session.flush(); UIApplication.shared.endBackgroundTask(t) } } }
    }
    private func rows(_ id: UUID?) -> [[String]] { if case .table(let r)? = e.block(id)?.kind, r.first?.isEmpty == false { r } else { [["", ""], ["", ""]] } }
    /// Tocco sotto l'ultima riga: si continua a scrivere da lì.
    private func end() {
        guard !e.session.readOnly, let l = e.blocks.last else { return }
        switch l.kind { case .table, .image, .equation, .rule, .code: e.append(); default: e.go(to: l.id, .max) }
    }
    @ViewBuilder private var notice: some View {
        if let m = e.session.error {
            HStack { Label(m, systemImage: "exclamationmark.triangle.fill").font(.callout); Button("Chiudi", systemImage: "xmark") { e.session.error = nil }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44) }.padding(.leading, 14).glassEffect(.regular, in: .rect(cornerRadius: 18)).padding(.horizontal)
        } else if e.session.readOnly { Label("Documento creato con una versione più recente: sola lettura", systemImage: "lock").font(.callout).padding(12).glassEffect() }
    }
    @ToolbarContentBuilder private var tools: some ToolbarContent {
        let s = e.session
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("modifica.annulla", systemImage: "arrow.uturn.backward") { s.undoLast() }.disabled(!s.canUndo)
            Button("Ripeti", systemImage: "arrow.uturn.forward") { s.redoLast() }.disabled(!s.canRedo)
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu("Inserisci", systemImage: "plus") { InsertMenu(e: e, pickPhotos: $pickPhotos) }.disabled(s.readOnly)
            Menu("Altro", systemImage: "ellipsis") {
                Button("Esporta in Word", systemImage: "doc.richtext") { e.export(word: true) }
                Button("Esporta in Markdown", systemImage: "arrow.down.doc") { e.export(word: false) }
                Button("Invia a…", systemImage: "paperplane") { e.sheet = .send }
                Divider()
                Button("Versioni", systemImage: "clock.arrow.circlepath") { e.sheet = .versions }
                Divider()
                Button("Chiedi all'AI", systemImage: "sparkles") { e.sheet = .ask }
                Button("Flashcard", systemImage: "rectangle.on.rectangle.angled") { e.sheet = .cards(e.selected) }
                Button("Strumenti", systemImage: "timer") { app.sheet = .tools }
            }
        }
    }
}

private struct InsertMenu: View {
    let e: DocEditor
    @Binding var pickPhotos: Bool
    var body: some View {
        Button("Immagine", systemImage: "photo") { pickPhotos = true }
        Button("Tabella", systemImage: "tablecells") { e.sheet = .table(nil) }
        Button("Formula", systemImage: "function") { e.sheet = .equation(nil) }
        Button("Link", systemImage: "link") { e.sheet = .link }
        Button("Linea", systemImage: "minus") { e.insert(Block(kind: .rule)) }
    }
}

/// Barra sopra la tastiera: tipo di blocco, stile del testo, posizione.
private struct BlockBar: View {
    let e: DocEditor
    @Binding var pickPhotos: Bool
    private static let kinds: [(String, String, Block.Kind)] = [(String(localized: "Testo"), "text.alignleft", .paragraph), (String(localized: "Titolo 1"), "1.square", .heading(1)), (String(localized: "Titolo 2"), "2.square", .heading(2)), (String(localized: "Titolo 3"), "3.square", .heading(3)), (String(localized: "Elenco puntato"), "list.bullet", .bullet), (String(localized: "Elenco numerato"), "list.number", .numbered), (String(localized: "Attività"), "checklist", .task(done: false)), (String(localized: "Citazione"), "text.quote", .quote), (String(localized: "Codice"), "curlybraces", .code)]
    var body: some View {
        if let id = e.editing, let b = e.block(id) {
            let image = b.blob != nil
            let row = HStack(spacing: 2) {
                    if !image {
                        Menu { ForEach(Self.kinds, id: \.0) { k in Button(k.0, systemImage: k.1) { e.setKind(k.2, of: id) } } } label: { icon(Self.kinds.first { $0.2 == b.kind }?.1 ?? "checklist") }.accessibilityLabel("Tipo di riga")
                    }
                    button(String(localized: "Grassetto"), "bold") { e.wrap("**") }
                    button(String(localized: "Corsivo"), "italic") { e.wrap("*") }
                    button(String(localized: "Barrato"), "strikethrough") { e.wrap("~~") }
                    button(String(localized: "Codice in linea"), "chevron.left.forwardslash.chevron.right") { e.wrap("`") }
                    links(b)
                    if b.isList { button(String(localized: "Meno rientro"), "decrease.indent") { e.indent(id, -1) }; button(String(localized: "Più rientro"), "increase.indent") { e.indent(id, 1) } }
                    Menu { BlockActions(e: e, id: id) } label: { icon("arrow.up.arrow.down") }.accessibilityLabel("Sposta o elimina la riga")
                    button(String(localized: "Chiudi la tastiera"), "keyboard.chevron.compact.down") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
                }.padding(.horizontal, 6)
            ViewThatFits(in: .horizontal) { row; ScrollView(.horizontal, showsIndicators: false) { row } }
                .fixedSize(horizontal: false, vertical: true)
                .glassEffect(.regular, in: .capsule).padding(.horizontal, 12)
        }
    }
    @ViewBuilder private func links(_ b: Block) -> some View {
        let l = Inline.runs(b.text).compactMap { $0.link.flatMap(Links.url) }
        if l.isEmpty { button(String(localized: "Link"), "link") { e.sheet = .link } } else {
            Menu {
                ForEach(Array(Set(l)).sorted { $0.absoluteString < $1.absoluteString }, id: \.self) { u in Button("Apri \(u.host() ?? "")", systemImage: "safari") { UIApplication.shared.open(u) } }
                Button("Nuovo link", systemImage: "plus") { e.sheet = .link }
            } label: { icon("link") }.accessibilityLabel("Link")
        }
    }
    private func icon(_ s: String) -> some View { Image(systemName: s).frame(width: 44, height: 44).contentShape(.rect) }
    private func button(_ t: String, _ s: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { icon(s) }.accessibilityLabel(t) }
}

private struct BlockActions: View {
    let e: DocEditor, id: UUID
    var body: some View {
        if !e.session.readOnly { actions }
    }
    @ViewBuilder private var actions: some View {
        Button("Sposta su", systemImage: "arrow.up") { e.move(id, -1) }.disabled(e.index(id) == 0)
        Button("Sposta giù", systemImage: "arrow.down") { e.move(id, 1) }.disabled(e.index(id) == e.blocks.count - 1)
        Button("Elimina", systemImage: "trash", role: .destructive) { e.delete(id) }
    }
}

private struct BlockRow: View {
    let e: DocEditor, block: Block, number: Int?
    /// Documento vuoto: si dice dove scrivere.
    var hint: Bool
    var body: some View {
        switch block.kind {
        case .rule: BlockPicture(block: block, assets: e.session.assets).padding(.vertical, 6).contentShape(.rect)
            .contextMenu { BlockActions(e: e, id: block.id) }.accessibilityElement(children: .ignore).accessibilityLabel("Divisore").accessibilityActions { BlockActions(e: e, id: block.id) }
        case .table: open(String(localized: "Tabella")) { e.sheet = .table(block.id) }
        case .equation: open(String(localized: "Formula")) { e.sheet = .equation(block.id) }
        case .image:
            VStack(alignment: .leading, spacing: 2) {
                BlockPicture(block: block, assets: e.session.assets).contextMenu { BlockActions(e: e, id: block.id) }
                ZStack(alignment: .topLeading) {
                    if block.text.isEmpty { Text("Didascalia").font(.footnote).foregroundStyle(.tertiary).padding(.top, 4).accessibilityHidden(true) }
                    BlockText(e: e, block: block, label: String(localized: "Didascalia"))
                }
            }.padding(.vertical, 6)
        default:
            HStack(alignment: .top, spacing: 8) {
                mark
                ZStack(alignment: .topLeading) {
                    if hint, block.text.isEmpty { Text("Scrivi qui").font(Font(block.kind.font)).foregroundStyle(.tertiary).padding(.top, 4).accessibilityHidden(true) }
                    BlockText(e: e, block: block)
                }
            }
            .modifier(BlockFrame(block: block))
        }
    }
    private func open(_ name: String, _ f: @escaping () -> Void) -> some View {
        BlockPicture(block: block, assets: e.session.assets).padding(.vertical, 6).contentShape(.rect).onTapGesture { if !e.session.readOnly { f() } }
            .contextMenu { Button("Modifica", systemImage: "pencil", action: f).disabled(e.session.readOnly); BlockActions(e: e, id: block.id) }
            .accessibilityElement(children: .combine).accessibilityLabel("\(name): \(block.plain)").accessibilityAddTraits(.isButton).accessibilityActions { BlockActions(e: e, id: block.id) }
    }
    @ViewBuilder private var mark: some View {
        if case .task(let done) = block.kind {
            Button { e.setKind(.task(done: !done), of: block.id) } label: { BlockMark(block: block, number: nil).frame(minWidth: 32, minHeight: 44, alignment: .topLeading).contentShape(.rect) }
                .buttonStyle(.plain).disabled(e.session.readOnly).accessibilityLabel(done ? "Fatto" : "Da fare").accessibilityHint("Cambia stato")
        } else { BlockMark(block: block, number: number) }
    }
}

// MARK: aspetto, uguale nell'editor, nelle versioni e nelle miniature
private struct BlockMark: View {
    let block: Block, number: Int?
    var body: some View {
        switch block.kind {
        case .bullet: Text(["•", "◦", "▪"][block.indent % 3]).padding(.top, 4).frame(minWidth: 18).accessibilityHidden(true)
        case .numbered: Text("\(number ?? 1).").monospacedDigit().padding(.top, 4).frame(minWidth: 22, alignment: .trailing)
        case .task(let done): Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(done ? Color.accentColor : .secondary).padding(.top, 4)
        default: EmptyView()
        }
    }
}
private struct BlockFrame: ViewModifier {
    let block: Block
    func body(content: Content) -> some View {
        switch block.kind {
        case .code: content.padding(.horizontal, 12).padding(.vertical, 6).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10)).padding(.vertical, 4)
        case .quote: content.padding(.leading, 14).overlay(alignment: .leading) { Capsule().fill(.tertiary).frame(width: 3) }.padding(.vertical, 2)
        case .heading: content.padding(.top, 10)
        default: content.padding(.leading, CGFloat(block.indent) * 24)
        }
    }
}
private struct BlockPicture: View {
    let block: Block, assets: Assets
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        switch block.kind {
        case .rule: Rectangle().fill(.separator).frame(height: 1).padding(.vertical, 8)
        case .table(let rows):
            // Fino a quattro colonne stanno nella pagina, oltre si scorre di lato.
            if (rows.first?.count ?? 0) <= 4 { grid(rows, .infinity) } else { ScrollView(.horizontal) { grid(rows, nil) } }
        case .equation:
            let c = UIColor.label.resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
            if let im = ObjectRenderer.latex(block.text, size: 22, color: c) { Image(uiImage: im).resizable().scaledToFit().frame(maxWidth: im.size.width, maxHeight: im.size.height).frame(maxWidth: .infinity) }
            else { Text(block.text).font(.body.monospaced()).foregroundStyle(.secondary) }
        case .image(let b):
            if let im = b.flatMap({ assets.image($0) }) { Image(uiImage: im).resizable().scaledToFit().frame(maxWidth: im.size.width, maxHeight: 520, alignment: .leading).clipShape(.rect(cornerRadius: 10)).accessibilityLabel(block.text.isEmpty ? String(localized: "Immagine") : block.plain) }
            else { Label("Immagine non disponibile", systemImage: "photo.badge.exclamationmark").foregroundStyle(.secondary) }
        default: EmptyView()
        }
    }
    private func grid(_ rows: [[String]], _ most: CGFloat?) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(rows.indices, id: \.self) { r in
                GridRow { ForEach(rows[r].indices, id: \.self) { c in
                    Text(rows[r][c].isEmpty ? " " : rows[r][c]).fontWeight(r == 0 ? .semibold : .regular).padding(.horizontal, 10).padding(.vertical, 7).frame(minWidth: most == nil ? 160 : 40, maxWidth: most ?? 160, alignment: .leading)
                } }
                if r < rows.count - 1 { Rectangle().fill(.separator).frame(height: 1) }
            }
        }.fixedSize(horizontal: false, vertical: true).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
    }
}

/// Documento fermo, per le versioni e le miniature.
struct DocumentPreview: View {
    let blocks: [Block], assets: Assets
    var body: some View {
        let n = Block.numbers(blocks)
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(blocks.enumerated()), id: \.element.id) { i, b in
                switch b.kind {
                case .rule, .table, .equation: BlockPicture(block: b, assets: assets).padding(.vertical, 6)
                case .image: BlockPicture(block: b, assets: assets).padding(.vertical, 6); if !b.text.isEmpty { Text(b.plain).font(.footnote).foregroundStyle(.secondary) }
                default: HStack(alignment: .top, spacing: 8) { BlockMark(block: b, number: n[i]); Text(text(b)).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading) }.modifier(BlockFrame(block: b))
                }
            }
        }
    }
    private func text(_ b: Block) -> AttributedString { (try? AttributedString(Inline.styled(b.text, b.kind, marks: false), including: \.uiKit)) ?? AttributedString(b.plain) }
    @MainActor static func image(_ blocks: [Block], _ a: Assets, width: CGFloat = 480) -> UIImage? {
        let r = ImageRenderer(content: DocumentPreview(blocks: Array(blocks.prefix(24)), assets: a).padding(24).frame(width: width, alignment: .topLeading).frame(height: width * 0.75, alignment: .top).clipped().background(.white).environment(\.colorScheme, .light))
        return r.uiImage
    }
}
