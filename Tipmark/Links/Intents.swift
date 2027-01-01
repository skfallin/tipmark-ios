import AppIntents
import UniformTypeIdentifiers

/// Una nota, un documento o un file, come li vedono Siri e Comandi Rapidi.
struct ItemEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Nota o documento"
    static let defaultQuery = ItemQuery()
    let id: UUID
    @Property(title: "Nome") var name: String
    let kind: ItemKind
    @MainActor init(_ i: Item) { id = i.id; kind = i.kind; name = i.name }
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(kind.title)", image: .init(systemName: kind.symbol)) }
}

struct ItemQuery: EntityStringQuery {
    @MainActor func entities(for ids: [UUID]) throws -> [ItemEntity] { let w = Set(ids); return try AppModel.shared().shareable.filter { w.contains($0.id) }.map(ItemEntity.init) }
    @MainActor func entities(matching q: String) throws -> [ItemEntity] { try AppModel.shared().shareable.filter { $0.name.localizedStandardContains(q) }.map(ItemEntity.init) }
    @MainActor func suggestedEntities() throws -> [ItemEntity] { try AppModel.shared().shareable.prefix(20).map(ItemEntity.init) }
}

enum IntentProblem: Error, CustomLocalizedStringResourceConvertible {
    case hidden, sealed
    var localizedStringResource: LocalizedStringResource {
        switch self { case .hidden: "Questo elemento non c'è più oppure è bloccato."; case .sealed: "Tipmark è bloccata. Apri l'app per cercare ed esportare." }
    }
}

extension AppModel {
    /// L'elemento, se nel frattempo non è stato bloccato o cestinato.
    fileprivate func shared(_ e: ItemEntity) throws -> Item {
        if lock.enabled { throw IntentProblem.sealed }
        guard let i = shareable.first(where: { $0.id == e.id }) else { throw IntentProblem.hidden }
        return i
    }
}

struct NewNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Nuova nota"
    static let description = IntentDescription("Apre Tipmark su una nota vuota.")
    static let supportedModes: IntentModes = .foreground
    @MainActor func perform() throws -> some IntentResult { try AppModel.shared().follow(.new); return .result() }
}

struct OpenItemIntent: OpenIntent {
    static let title: LocalizedStringResource = "Apri nota"
    static let description = IntentDescription("Apre una nota o un documento in Tipmark.")
    @Parameter(title: "Nota") var target: ItemEntity
    @MainActor func perform() throws -> some IntentResult { try AppModel.shared().follow(.open(target.id)); return .result() }
}

struct CreateDocumentIntent: AppIntent {
    static let title: LocalizedStringResource = "Crea documento"
    static let description = IntentDescription("Crea un documento con il testo indicato, senza aprire l'app. Capisce il Markdown.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Testo", inputOptions: .init(multiline: true), requestValueDialog: "Che cosa ci scrivo?") var text: String
    @Parameter(title: "Nome") var name: String?
    static var parameterSummary: some ParameterSummary { Summary("Crea un documento con \(\.$text)") { \.$name } }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<ItemEntity> & ProvidesDialog {
        let app = try AppModel.shared()
        if app.lock.enabled { throw IntentProblem.sealed }
        let i = try app.addDocument(name: name ?? "", text: text)
        app.refreshIndex(); await app.refreshWidgets()
        return .result(value: ItemEntity(i), dialog: "Ho creato «\(i.name)».")
    }
}

struct SearchIntent: AppIntent {
    static let title: LocalizedStringResource = "Cerca nelle note"
    static let description = IntentDescription("Cerca nei titoli, nella scrittura a mano, nei PDF e nei testi.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Testo da cercare", requestValueDialog: "Che cosa cerco?") var query: String
    static var parameterSummary: some ParameterSummary { Summary("Cerca \(\.$query) nelle note") }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[ItemEntity]> & ProvidesDialog {
        let app = try AppModel.shared()
        if app.lock.enabled { throw IntentProblem.sealed }
        var seen: Set<UUID> = []
        let found = try await app.search(query).compactMap { h in seen.insert(h.item).inserted ? app.library.items[h.item] : nil }.filter { $0.kind != .folder }
        return .result(value: found.map(ItemEntity.init), dialog: found.isEmpty ? "Non ho trovato niente." : found.count == 1 ? "Ho trovato «\(found[0].name)»." : "Ho trovato \(found.count) risultati.")
    }
}

struct ExportIntent: AppIntent {
    static let title: LocalizedStringResource = "Esporta nota"
    static let description = IntentDescription("Dà il PDF di una nota, il file Word di un documento oppure il file originale.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Nota") var item: ItemEntity
    static var parameterSummary: some ParameterSummary { Summary("Esporta \(\.$item)") }
    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let app = try AppModel.shared(), i = try app.shared(item), ext = i.exportExtension
        let d = try await Exporter.whole(i, app.library.package(i.id))
        return .result(value: IntentFile(data: d, filename: FileName.safe(i.name, ext: ext), type: UTType(filenameExtension: ext)))
    }
}

struct TipmarkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NewNoteIntent(), phrases: ["Nuova nota in \(.applicationName)", "Crea una nota in \(.applicationName)"], shortTitle: "Nuova nota", systemImageName: "square.and.pencil")
        AppShortcut(intent: OpenItemIntent(), phrases: ["Apri \(\.$target) in \(.applicationName)", "Apri una nota in \(.applicationName)"], shortTitle: "Apri nota", systemImageName: "scribble.variable")
        AppShortcut(intent: SearchIntent(), phrases: ["Cerca in \(.applicationName)", "Cerca nelle note di \(.applicationName)"], shortTitle: "Cerca", systemImageName: "magnifyingglass")
        AppShortcut(intent: CreateDocumentIntent(), phrases: ["Crea un documento in \(.applicationName)"], shortTitle: "Crea documento", systemImageName: "doc.badge.plus")
        AppShortcut(intent: ExportIntent(), phrases: ["Esporta \(\.$item) da \(.applicationName)", "Esporta una nota da \(.applicationName)"], shortTitle: "Esporta", systemImageName: "square.and.arrow.up")
    }
}
