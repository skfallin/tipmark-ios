import SwiftUI
import WidgetKit

@main struct TipmarkWidgets: WidgetBundle {
    var body: some Widget { RecentWidget(); FavoriteWidget(); NewNoteWidget() }
}

struct RecentWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Recenti", provider: FeedProvider(list: \.recent)) { ItemsView(title: String(localized: "Recenti"), empty: String(localized: "Le note che apri compaiono qui"), items: $0.items) }
            .configurationDisplayName("Recenti").description("Le ultime note che hai aperto.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
struct FavoriteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Preferiti", provider: FeedProvider(list: \.favorite)) { ItemsView(title: String(localized: "Preferiti"), empty: String(localized: "Le note preferite compaiono qui"), items: $0.items) }
            .configurationDisplayName("Preferiti").description("Le note che hai segnato come preferite.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
struct NewNoteWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Nuova", provider: FeedProvider(list: \.recent)) { _ in NewNoteView() }
            .configurationDisplayName("Nuova nota").description("Un tocco e scrivi.")
            .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct FeedEntry: TimelineEntry { let date = Date(); var items: [Feed.Entry] }
/// L'app avvisa quando l'elenco cambia, quindi non serve nessun orario.
struct FeedProvider: TimelineProvider {
    let list: KeyPath<Feed, [Feed.Entry]> & Sendable
    func placeholder(in context: Context) -> FeedEntry { FeedEntry(items: []) }
    func getSnapshot(in context: Context, completion: @escaping (FeedEntry) -> Void) { completion(FeedEntry(items: Feed.read()[keyPath: list])) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<FeedEntry>) -> Void) { completion(Timeline(entries: [FeedEntry(items: Feed.read()[keyPath: list])], policy: .never)) }
}

private struct ItemsView: View {
    let title: String, empty: String, items: [Feed.Entry]
    @Environment(\.widgetFamily) private var family
    var body: some View {
        Group {
            if items.isEmpty {
                ContentUnavailableView(title, systemImage: "scribble.variable", description: Text(empty))
            } else if family == .systemSmall {
                Tile(item: items[0]).widgetURL(DeepLink.open(items[0].id).url)
            } else {
                let rows = family == .systemLarge ? 2 : 1
                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    ForEach(0..<rows, id: \.self) { r in
                        GridRow {
                            ForEach(0..<3, id: \.self) { c in
                                if r * 3 + c < items.count { let i = items[r * 3 + c]; Link(destination: DeepLink.open(i.id).url) { Tile(item: i) } } else { Color.clear }
                            }
                        }
                    }
                }
            }
        }
        .containerBackground(.background, for: .widget)
    }
}

private struct Tile: View {
    let item: Feed.Entry
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color(.secondarySystemBackground)
                .overlay(alignment: .topLeading) {
                    if let u = Feed.image(item.id), let im = UIImage(contentsOfFile: u.path) { Image(uiImage: im).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill() }
                    else { Image(systemName: item.symbol).font(.title).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
                .clipShape(.rect(cornerRadius: 10))
            Text(item.name).font(.caption.weight(.semibold)).lineLimit(1)
            Text(item.date, format: .dateTime.day().month()).font(.caption2).foregroundStyle(.secondary)
        }
        .privacySensitive()
        .accessibilityElement(children: .ignore).accessibilityLabel(item.name).accessibilityAddTraits(.isButton)
    }
}

private struct NewNoteView: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        Group {
            if family == .accessoryCircular { ZStack { AccessoryWidgetBackground(); Image(systemName: "square.and.pencil").font(.title2) } }
            else {
                VStack(alignment: .leading) {
                    Image(systemName: "square.and.pencil").font(.largeTitle).foregroundStyle(.tint)
                    Spacer()
                    Text("Nuova nota").font(.headline)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Nuova nota").accessibilityAddTraits(.isButton)
        .containerBackground(.background, for: .widget)
        .widgetURL(DeepLink.new.url)
    }
}
