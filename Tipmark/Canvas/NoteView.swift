import SwiftUI
import PhotosUI
import PencilKit
import AVKit

private struct StageView: UIViewRepresentable {
    let c: CanvasController
    func makeUIView(context: Context) -> LayerStage { c.stage }
    func updateUIView(_ v: LayerStage, context: Context) {}
}

/// Apre la nota, la salva quando si esce o si va in sottofondo.
struct NoteScreen: View {
    let id: UUID
    @Environment(AppModel.self) private var app
    @State private var problem: String?
    var body: some View {
        Group {
            if let c = app.canvas, c.session.id == id { NoteView(c: c).id(id) }
            else if let problem { ContentUnavailableView("Nota non apribile", systemImage: "exclamationmark.triangle", description: Text(problem)) }
            else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: id) { do { try await app.open(id) } catch { problem = error.localizedDescription } }
        .navigationTitle(app.library.items[id]?.name ?? "").navigationBarTitleDisplayMode(.inline)
    }
}

struct NoteView: View {
    @Bindable var c: CanvasController
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var system
    @Environment(\.horizontalSizeClass) private var width
    @State private var photos: [PhotosPickerItem] = []
    @State private var pickPhotos = false
    @State private var pickFile = false
    @State private var naming = false
    @State private var favorites = ToolPalette.favorites
    var body: some View {
        StageView(c: c).ignoresSafeArea()
            .overlay(alignment: .top) { notices.environment(\.colorScheme, scheme) }
            .overlay(alignment: .bottom) { bars.padding(.bottom, 12).environment(\.colorScheme, scheme) }
            .toolbar { tools }
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbarColorScheme(ColorScheme(c.session.content.style), for: .navigationBar)
            .sheet(item: $c.sheet, onDismiss: { if c.mode != .frame, c.finder == nil { c.showTools(true) } }) { panel($0) }
            .aiConsent($c.consent) { c.answerSelection(to: $0) }
            .onChange(of: app.sheet) { _, s in c.showTools(s == nil && c.mode != .frame && c.finder == nil) }
            .onChange(of: c.sheet?.id) { _, s in if s != nil { c.showTools(false) } }
            .photosPicker(isPresented: $pickPhotos, selection: $photos, maxSelectionCount: 10, matching: .any(of: [.images, .videos]))
            .fileImporter(isPresented: $pickFile, allowedContentTypes: [.image, .movie], allowsMultipleSelection: true) { r in if case .success(let l) = r { c.session.hold { for u in l { await c.insertFile(u) } } } }
            .onChange(of: photos) { _, list in guard !list.isEmpty else { return }; photos = []; c.session.hold { await add(list) } }
            .onChange(of: phase) { _, p in if p != .active { Task { await saveInBackground() } } }
            // Gli strumenti seguono la tela nella finestra: chiudendo il Duo la vista nuova compare prima che la vecchia sparisca.
            .onDisappear { c.endEditing() }
    }
    private var scheme: ColorScheme { ColorScheme(c.session.content.style) ?? system }
    private func saveInBackground() async {
        let t = UIApplication.shared.beginBackgroundTask(); c.endEditing(); c.stage.catchUp(); try? await c.session.flush(); UIApplication.shared.endBackgroundTask(t)
    }
    private func add(_ list: [PhotosPickerItem]) async {
        for i in list {
            do {
                if i.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) { if let v = try await i.loadTransferable(type: PickedVideo.self) { await c.insertVideo(v.url); try? FileManager.default.removeItem(at: v.url) } }
                else if let d = try await i.loadTransferable(type: Data.self) { await c.insertImage(d) }
            } catch { c.session.error = error.localizedDescription }
        }
    }
    @ViewBuilder private var notices: some View {
        let s = c.session
        VStack(spacing: 8) {
            if let e = s.error {
                HStack { Label(e, systemImage: "exclamationmark.triangle.fill").font(.callout); Button("Chiudi", systemImage: "xmark") { s.error = nil }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44) }.padding(.leading, 14).glassEffect(.regular, in: .rect(cornerRadius: 18))
            }
            TimerChip()
            if c.linking != nil {
                HStack { Text("Tocca l'elemento a cui collegare").font(.callout); Button("Annulla") { c.linking = nil }.frame(minHeight: 44) }.padding(.horizontal, 14).glassEffect()
            }
            if c.recorder != nil || c.starting != nil { RecordingBar(c: c) }
            if let p = c.playback { PlaybackBar(c: c, p: p) }
            if let t = c.thinking {
                HStack { ProgressView(); Text(t.name).font(.callout); Button("Interrompi") { t.work.cancel() }.frame(minHeight: 44) }.padding(.horizontal, 14).glassEffect().announces(t.name)
            }
            if s.readOnly { Label("Nota creata con una versione più recente: sola lettura", systemImage: "lock").font(.callout).padding(12).glassEffect() }
            if !s.broken.isEmpty { Label("Un livello non si legge: i suoi dati sono conservati e non vengono toccati", systemImage: "exclamationmark.triangle").font(.callout).padding(12).glassEffect(.regular, in: .rect(cornerRadius: 18)) }
        }.padding(.horizontal).padding(.top, 8).announces(s.error)
    }
    @ViewBuilder private var bars: some View {
        if let f = c.finder { FindBar(c: c, f: f) } else if let s = c.editingText { TextStyleBar(style: s, change: c.restyle, branch: c.editedNode.map { id in { c.addBranch(to: id) } }, done: c.endEditing) } else if c.mode == .frame { FrameBar(c: c) }
    }
    /// Da chiuso stanno in "Altro": la barra arriverebbe sotto la tavolozza delle penne.
    private var finding: some View { Button("Cerca nella nota", systemImage: "magnifyingglass") { c.startFinding() } }
    private var layers: some View { Button("Livelli", systemImage: "square.3.layers.3d") { c.sheet = .layers } }
    @ViewBuilder private var writing: some View {
        Button("Il mio font", systemImage: "signature") { c.sheet = .font }
        Button("Aiuto alla scrittura", systemImage: "wand.and.rays") { c.sheet = .penHelp }
        Toggle("Il dito scrive", systemImage: "hand.draw", isOn: $c.fingerDraws)
        Menu("Penne preferite", systemImage: "star") {
            ForEach(favorites) { f in Button { c.use(f) } label: { Label(f.spoken, systemImage: "pencil.tip") }.tint(Color(hex: f.color)) }
            Button("Aggiungi quella in uso", systemImage: "plus") { let p = c.pen; favorites.append(FavoritePen(type: p.inkType.rawValue, color: p.color.hex, width: p.width)); ToolPalette.favorites = favorites }
            if !favorites.isEmpty { Menu("Togli", systemImage: "minus") { ForEach(favorites) { f in Button(f.spoken, role: .destructive) { favorites.removeAll { $0.id == f.id }; ToolPalette.favorites = favorites } } } }
        }
    }
    @ToolbarContentBuilder private var tools: some ToolbarContent {
        let s = c.session
        ToolbarItemGroup(placement: .topBarTrailing) {
            if c.isRotated { Button("0°") { c.straighten() }.accessibilityLabel("Raddrizza la nota") }
            Button("modifica.annulla", systemImage: "arrow.uturn.backward") { s.undoLast() }.disabled(!s.canUndo)
            Button("Ripeti", systemImage: "arrow.uturn.forward") { s.redoLast() }.disabled(!s.canRedo)
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu("Inserisci", systemImage: "plus") {
                Button("Foto o video", systemImage: "photo.on.rectangle") { pickPhotos = true }
                if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Fotocamera", systemImage: "camera") { c.sheet = .camera } }
                Button("Da File", systemImage: "folder") { pickFile = true }
                Button("Incolla", systemImage: "document.on.clipboard") { c.paste() }.disabled(!c.canPaste)
                Divider()
                Menu("Testo e oggetti", systemImage: "textformat") {
                    Button("Testo", systemImage: "textformat") { c.insertText() }
                    Button("Testo nella mia calligrafia", systemImage: "signature") { c.sheet = .handText }
                    Button("Tabella", systemImage: "tablecells") { let r = Array(repeating: Array(repeating: "", count: 3), count: 3); if let o = c.insert(.table(r), size: CanvasController.tableSize(r), name: String(localized: "Tabella")) { c.sheet = .table(o.id) } }
                    Button("Mappa mentale", systemImage: "point.3.connected.trianglepath.dotted") { c.newMap() }
                    Button("Link", systemImage: "link") { c.sheet = .link(nil) }
                    Button("Formula", systemImage: "function") { c.sheet = .latex(nil) }
                }
                Button(c.recorder == nil ? "Registra audio" : "Ferma la registrazione", systemImage: "mic") { Task { if c.recorder == nil { await c.startRecording() } else { await c.finishRecording() } } }
                Divider()
                Button("Puntina qui", systemImage: "mappin") { c.addPin(at: c.stage.middle) }
            }.disabled(s.readOnly)
            // Un tocco accende o spegne la penna, tenendo premuto si aprono le impostazioni di scrittura.
            Menu("Matita", systemImage: c.penOn ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle") { writing.tint(.primary) } primaryAction: { c.penOn.toggle() }
                .tint(c.penOn ? Color.accentColor : nil).disabled(c.mode == .frame)
                .accessibilityValue(c.penOn ? "Accesa" : "Spenta").accessibilityHint("Tieni premuto per le impostazioni di scrittura")
            // Sempre a portata di dito: un tocco per il lazo, un altro per tornare alla penna di prima.
            Toggle("Lazo", systemImage: "lasso", isOn: Binding(get: { c.mode == .lasso }, set: { c.use($0 ? .lasso : .ink) })).disabled(c.mode == .frame || !c.penOn)
            if width != .compact { finding; layers }
            // La tavolozza delle penne copre il fondo dei menu lunghi: i gruppi sono sottomenu.
            Menu("Altro", systemImage: "ellipsis") {
                if width == .compact { finding; layers; Divider() }
                Menu("Esporta e invia", systemImage: "square.and.arrow.up") {
                    Button("Esporta e condividi", systemImage: "square.and.arrow.up") { c.exporting = c.selection.isEmpty ? .note : .selection; c.sheet = .export }
                    Button("Invia a…", systemImage: "paperplane") { c.sheet = .send }
                    Button("Nuova cornice", systemImage: "crop") { c.newFrame() }.disabled(s.readOnly)
                }
                if s.content.layout == .paged { Button("Pagine", systemImage: "doc.on.doc") { c.sheet = .pages } }
                Button("Carta", systemImage: "squareshape.split.3x3") { c.sheet = .paper }.disabled(s.readOnly)
                Button("Puntine", systemImage: "mappin.and.ellipse") { c.sheet = .pins }
                Button("Versioni", systemImage: "clock.arrow.circlepath") { c.sheet = .versions }
                Menu("Studio e AI", systemImage: "sparkles") {
                    if !c.selection.isEmpty { Button("Rispondi alla selezione", systemImage: "sparkles") { c.answerSelection() }.disabled(c.thinking != nil) }
                    Button("Chiedi all'AI", systemImage: "text.bubble") { c.sheet = .ask(whole: c.selection.isEmpty) }
                    Button("Flashcard", systemImage: "rectangle.on.rectangle.angled") { c.sheet = .cards(nil) }
                    Button("Strumenti", systemImage: "timer") { app.sheet = .tools }
                    if c.tapes.all > 0 { let hidden = c.tapes.revealed < c.tapes.all; Button(hidden ? "Scopri tutti i nastri" : "Copri tutti i nastri", systemImage: hidden ? "eye" : "eye.slash") { c.revealTapes(hidden) } }
                }
            }
        }
    }
    @ViewBuilder private func panel(_ s: CanvasSheet) -> some View {
        switch s {
        case .ask(let whole):
            let s = c.session
            AskView(hint: whole ? String(localized: "In questa nota non c'è testo") : String(localized: "Nella selezione non c'è testo"), load: { await c.askable(whole) }, insert: s.readOnly ? nil : { c.insertText($0, edit: false) }, addCards: s.readOnly ? nil : { new in s.edit(String(localized: "Flashcard")) { $0.content.cards += new } })
        case .pin(let id): PinEditor(c: c, id: id)
        case .pins: PinList(c: c)
        case .send: SendView(s: c.session)
        case .layers: LayersPanel(c: c)
        case .paper: PaperPanel(c: c)
        case .pages: PagesPanel(c: c)
        case .versions: VersionsPanel(s: c.session) { c.sheet = nil }
        case .export: ExportPanel(c: c)
        case .table(let id): if let o = c.object(id), case .table(let r) = o.kind { TableEditor(rows: r) { c.saveTable(id, $0) } }
        case .latex(let id): LatexEditor(text: id.flatMap(c.object).flatMap { if case .latex(let t, _) = $0.kind { t } else { nil } } ?? "") { c.saveLatex(id, $0) }
        case .link: LinkEditor { c.insertLink($0) }
        case .cards(let t): CardsPanel(s: c.session, draft: t)
        case .font: FontCreatorView(root: c.session.library.root)
        case .penHelp: PenHelpView(c: c)
        case .answer(let t, let why): AnswerView(text: t, why: why)
        case .handText: PersonalTextView(c: c, tidy: false)
        case .tidy: PersonalTextView(c: c, tidy: true)
        case .transcript(let id): TranscriptPanel(c: c, id: id)
        case .camera: CameraPicker { d in c.sheet = nil; if let d { Task { await c.insertImage(d) } } }.ignoresSafeArea()
        case .video(let id): if let o = c.object(id), case .video(let b, _) = o.kind, let u = try? c.session.package.blobURL(b) { VideoSheet(url: u) }
        }
    }
}
struct VideoSheet: View {
    @State private var player: AVPlayer
    init(url: URL) { _player = State(initialValue: AVPlayer(url: url)) }
    var body: some View { VideoPlayer(player: player).ignoresSafeArea().task { await AudioUse.listen(); if !Task.isCancelled { player.play() } }.onDisappear { player.pause() } }
}
extension FavoritePen {
    var title: String {
        switch PKInkingTool.InkType(rawValue: type) {
        case .pen: String(localized: "Penna"); case .pencil: String(localized: "Matita"); case .marker: String(localized: "Evidenziatore"); case .monoline: String(localized: "Monolinea"); case .fountainPen: String(localized: "Stilografica"); case .watercolor: String(localized: "Acquerello"); case .crayon: String(localized: "Pastello"); default: String(localized: "Pennino")
        }
    }
}
