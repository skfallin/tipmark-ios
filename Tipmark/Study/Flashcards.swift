import SwiftUI
import PencilKit

enum Grade: CaseIterable { case again, hard, good, easy
    var title: String { switch self { case .again: String(localized: "voto.ripeti", defaultValue: "Ripeti"); case .hard: String(localized: "Difficile"); case .good: String(localized: "Bene"); case .easy: String(localized: "Facile") } }
    var tint: Color { switch self { case .again: .red; case .hard: .orange; case .good: .green; case .easy: .blue } }
}
enum Review {
    /// Quando rivedere una carta: ogni risposta giusta allunga l'attesa, "Ripeti" la azzera.
    static func next(_ c: Flashcard, grade: Grade, now: Date = .now) -> Flashcard {
        var n = c
        let good = switch c.interval { case 0: 1; case 1, 2: 3; default: Int((Double(c.interval) * c.ease).rounded()) }
        switch grade {
        case .again: n.interval = 0; n.ease = max(1.3, c.ease - 0.2)
        case .hard: n.interval = c.interval == 0 ? 1 : Int((Double(c.interval) * 1.2).rounded(.up)); n.ease = max(1.3, c.ease - 0.15)
        case .good: n.interval = good
        case .easy: n.interval = max(good + 1, c.interval == 0 ? 4 : c.interval == 1 ? 7 : Int((Double(good) * 1.3).rounded())); n.ease = c.ease + 0.15
        }
        n.interval = min(n.interval, 3650)
        let day = Calendar.current.startOfDay(for: now)
        n.due = n.interval == 0 ? now : Calendar.current.date(byAdding: .day, value: n.interval, to: day) ?? now
        return n
    }
    static func wait(_ days: Int) -> String { days == 0 ? String(localized: "Fra poco") : days == 1 ? String(localized: "1 giorno") : days < 60 ? String(localized: "\(days) giorni") : days < 730 ? String(localized: "\(days / 30) mesi") : String(localized: "\(days / 365) anni") }
}
extension Flashcard { func isDue(_ now: Date = .now) -> Bool { due <= now } }

/// Le carte di una nota o di un documento, lette senza aprirli.
struct Deck: Identifiable {
    var id: UUID, name: String, cards: [Flashcard]
    var due: [Flashcard] { cards.filter { $0.isDue() } }

    @MainActor static func all(in l: Library) async -> [Deck] {
        let items = l.open.filter { $0.kind != .folder && $0.kind != .file }.map { ($0.id, $0.name, l.package($0.id)) }
        return await Task.detached(priority: .utility) {
            items.compactMap { id, name, p in
                guard let c = try? p.cards(), !c.isEmpty else { return nil }
                return Deck(id: id, name: name, cards: c)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }.value
    }
    static func save(_ c: Flashcard, in p: Package) throws {
        var n = try p.content()
        guard let i = n.cards.firstIndex(where: { $0.id == c.id }) else { return }
        n.cards[i] = c; try p.write(content: n)
    }
}
private extension Package {
    /// Quasi tutte le note non hanno carte: si vede dal testo, senza decodificare tutto.
    func cards() throws -> [Flashcard] {
        let d = try Data(contentsOf: contentURL, options: .mappedIfSafe)
        guard d.range(of: Data(#""cards":[]"#.utf8)) == nil else { return [] }
        return try JSONDecoder().decode(NoteContent.self, from: d).cards
    }
}

// MARK: carte di una nota
struct CardsPanel: View {
    let s: NoteSession
    /// Testo da cui nasce subito una carta nuova.
    var draft: String?
    private enum Page: Identifiable, Hashable { case card(Flashcard.ID?), review([Flashcard.ID]); var id: Self { self } }
    @State private var page: Page?
    @State private var started = false
    var body: some View {
        let cards = s.content.cards, due = cards.filter { $0.isDue() }
        Panel(title: String(localized: "Flashcard")) {
            List {
                if !cards.isEmpty {
                    Section {
                        Button(due.isEmpty ? "Ripassa tutte" : "Ripassa \(due.count) in scadenza", systemImage: "rectangle.on.rectangle.angled") { page = .review((due.isEmpty ? cards : due).map(\.id)) }.disabled(s.readOnly)
                    } footer: { if due.isEmpty { Text("Per oggi sei a posto.") } }
                }
                Section {
                    ForEach(cards) { c in
                        Button { page = .card(c.id) } label: {
                            HStack {
                                VStack(alignment: .leading) { Text(c.front).lineLimit(2); Text(c.back).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                                Spacer()
                                Text(c.isDue() ? String(localized: "Da ripassare") : c.due.formatted(.dateTime.day().month())).font(.caption).foregroundStyle(c.isDue() ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            }.contentShape(.rect)
                        }.buttonStyle(.plain).disabled(s.readOnly)
                    }.onDelete(perform: s.readOnly ? nil : { i in let ids = Set(i.map { cards[$0].id }); s.edit(String(localized: "Elimina flashcard")) { $0.content.cards.removeAll { ids.contains($0.id) } } })
                    if !s.readOnly { Button("Nuova flashcard", systemImage: "plus") { page = .card(nil) } }
                }
            }
            .sheet(item: $page) { p in
                switch p {
                case .card(let id): CardEditor(card: cards.first { $0.id == id } ?? Flashcard(front: started ? "" : draft ?? "", back: ""), isNew: id == nil) { save($0) }.onDisappear { started = true }
                case .review(let ids): ReviewView(cards: cards.filter { ids.contains($0.id) }.map { (s.id, $0) }) { _, c in s.quiet { n in if let i = n.cards.firstIndex(where: { $0.id == c.id }) { n.cards[i] = c } } }
                }
            }
            .onAppear { if draft != nil, !started, page == nil { page = .card(nil) } }
        }
    }
    private func save(_ c: Flashcard) {
        s.edit(String(localized: "Flashcard")) { n in if let i = n.content.cards.firstIndex(where: { $0.id == c.id }) { n.content.cards[i] = c } else { n.content.cards.append(c) } }
    }
}
private struct CardEditor: View {
    @State var card: Flashcard
    let isNew: Bool
    var save: (Flashcard) -> Void
    @FocusState private var back: Bool?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let empty = [card.front, card.back].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        NavigationStack {
            Form {
                Section("Domanda") { TextField("Davanti", text: $card.front, axis: .vertical).lineLimit(2...8).focused($back, equals: false) }
                Section("Risposta") { TextField("Dietro", text: $card.back, axis: .vertical).lineLimit(2...8).focused($back, equals: true) }
            }
            .navigationTitle(isNew ? "Nuova flashcard" : "Flashcard").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salva", systemImage: "checkmark") { save(card); dismiss() }.disabled(empty) }
            }
            .onAppear { if isNew { back = !card.front.isEmpty } }
        }.presentationDetents([.medium, .large]).interactiveDismissDisabled()
    }
}

// MARK: ripasso
struct ReviewView: View {
    @State private var queue: [(UUID, Flashcard)]
    @State private var shown = false
    @State private var done = 0
    var save: (UUID, Flashcard) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var still
    init(cards: [(UUID, Flashcard)], save: @escaping (UUID, Flashcard) -> Void) { _queue = State(initialValue: cards.shuffled()); self.save = save }
    var body: some View {
        NavigationStack {
            Group {
                if let (item, c) = queue.first {
                    VStack(spacing: 16) {
                        Button { withAnimation(still ? nil : .snappy) { shown = true } } label: { face(c) }.buttonStyle(.plain).accessibilityHint(shown ? "" : "Mostra la risposta")
                        if shown { grades(c, item) } else { Button("Mostra la risposta") { withAnimation(still ? nil : .snappy) { shown = true } }.buttonStyle(.borderedProminent).controlSize(.large).frame(minHeight: 60) }
                    }.padding()
                } else {
                    ContentUnavailableView("Ripasso finito", systemImage: "checkmark.circle", description: Text(done == 1 ? "Una carta ripassata." : "\(done) carte ripassate."))
                }
            }
            .navigationTitle(queue.isEmpty ? "Ripasso" : queue.count == 1 ? "Ultima carta" : "\(queue.count) carte").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Chiudi", systemImage: "xmark") { dismiss() } } }
        }.presentationDetents([.large])
    }
    private func face(_ c: Flashcard) -> some View {
        ViewThatFits(in: .vertical) { text(c); ScrollView { text(c) } }
            .frame(maxWidth: 640, maxHeight: .infinity).background(.background.secondary, in: .rect(cornerRadius: 24)).contentShape(.rect)
    }
    private func text(_ c: Flashcard) -> some View {
        VStack(spacing: 20) {
            Text(c.front).font(shown ? .headline : .title2.weight(.medium)).foregroundStyle(shown ? .secondary : .primary)
            if shown { Divider().frame(maxWidth: 120); Text(c.back).font(.title2.weight(.medium)) }
        }.multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
    }
    private func grades(_ c: Flashcard, _ item: UUID) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { ForEach(Grade.allCases, id: \.self) { button($0, c, item) } }.frame(maxWidth: 640)
            Grid { GridRow { button(.again, c, item); button(.hard, c, item) }; GridRow { button(.good, c, item); button(.easy, c, item) } }
        }.frame(minHeight: 60)
    }
    private func button(_ g: Grade, _ c: Flashcard, _ item: UUID) -> some View {
        let n = Review.next(c, grade: g)
        return Button {
            save(item, n); shown = false; queue.removeFirst()
            if g == .again { queue.append((item, n)) } else { done += 1 }
        } label: { VStack(spacing: 2) { Text(g.title).fontWeight(.semibold); Text(Review.wait(n.interval)).font(.caption) }.lineLimit(1).fixedSize().foregroundStyle(Color.primary).frame(maxWidth: .infinity, minHeight: 44) }
            .buttonStyle(.bordered).tint(g.tint)
    }
}

/// Le carte di tutta la libreria.
struct ReviewPlace: View {
    @Environment(AppModel.self) private var app
    private struct Round: Identifiable { let id = UUID(); var cards: [(UUID, Flashcard)] }
    @State private var round: Round?
    var body: some View {
        let decks = app.decks, due = decks.flatMap { d in d.due.map { (d.id, $0) } }
        List {
            if !decks.isEmpty {
                Section {
                    Button(due.isEmpty ? "Niente da ripassare oggi" : due.count == 1 ? "Ripassa 1 carta" : "Ripassa \(due.count) carte", systemImage: "rectangle.on.rectangle.angled") { round = Round(cards: due) }.disabled(due.isEmpty)
                }
                Section("Note con flashcard") {
                    ForEach(decks) { d in
                        Button { app.path.append(d.id) } label: { LabeledContent { Text(d.due.isEmpty ? "\(d.cards.count)" : "\(d.due.count) di \(d.cards.count) da ripassare") } label: { Label(d.name, systemImage: app.library.items[d.id]?.kind.symbol ?? "doc") }.contentShape(.rect) }.buttonStyle(.plain)
                            .swipeActions { Button("Ripassa", systemImage: "rectangle.on.rectangle.angled") { round = Round(cards: d.cards.map { (d.id, $0) }) }.tint(.accentColor) }
                            .contextMenu { Button("Ripassa tutte", systemImage: "rectangle.on.rectangle.angled") { round = Round(cards: d.cards.map { (d.id, $0) }) } }
                    }
                }
            }
        }
        .overlay { if decks.isEmpty { ContentUnavailableView("Nessuna flashcard", systemImage: "rectangle.on.rectangle.angled", description: Text("Apri una nota e scegli Altro, Flashcard. Oppure seleziona qualcosa e scegli Crea flashcard.")) } }
        .navigationTitle("Ripasso")
        .task { await app.refreshDecks() }
        .sheet(item: $round, onDismiss: { Task { await app.refreshDecks() } }) { r in ReviewView(cards: r.cards) { id, c in Task { await app.save(c, in: id) } } }
    }
}

extension CanvasController {
    /// Il testo di ciò che è selezionato, scrittura a mano compresa, diventa la domanda.
    func cardFromSelection() {
        Task { sheet = .cards(await selectedText()) }
    }
}
