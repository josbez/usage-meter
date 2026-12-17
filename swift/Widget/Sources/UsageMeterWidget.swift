import AppIntents
import SwiftUI
import UsageCore
import WidgetKit

let widgetKind = "UsageMeter"

struct UsageEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    /// Small: the pinned source; large: the pinned trend source. nil = automatic.
    let pinned: String?
    let trendView: String
}

/// One timeline from one snapshot: countdowns, a passed reset and going stale
/// are timeline entries (widgetTimelineDates); the app reloads after each fetch.
func makeTimeline(pinned: String?) -> Timeline<UsageEntry> {
    let snap = Shared.snapshot(), view = Shared.trendView(), now = Date()
    let dates = snap.map { widgetTimelineDates($0, from: now) } ?? [now]
    return Timeline(entries: dates.map { UsageEntry(date: $0, snapshot: snap, pinned: pinned, trendView: view) },
                    policy: .atEnd)
}

// MARK: - macOS 14+: source in "Edit Widget", buttons

@available(macOS 14.0, *)
struct SourceEntity: AppEntity {
    static let autoID = "auto"
    let id: String
    let name: String
    static var typeDisplayRepresentation: TypeDisplayRepresentation = TypeDisplayRepresentation(name: "widget_param_source")
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    static var defaultQuery = SourceQuery()

    static var auto: SourceEntity {
        SourceEntity(id: autoID, name: Shared.t("widget_source_auto", Shared.lang(Shared.snapshot())))
    }
}

@available(macOS 14.0, *)
struct SourceQuery: EntityQuery {
    func all() -> [SourceEntity] {
        [SourceEntity.auto] + (Shared.snapshot()?.sources ?? []).map { SourceEntity(id: $0.id, name: $0.name) }
    }
    func entities(for identifiers: [String]) async throws -> [SourceEntity] {
        all().filter { identifiers.contains($0.id) }
    }
    func suggestedEntities() async throws -> [SourceEntity] { all() }
    func defaultResult() async -> SourceEntity? { SourceEntity.auto }
}

@available(macOS 14.0, *)
struct SourceConfigIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "widget_param_source"
    @Parameter(title: "widget_param_source")
    var source: SourceEntity?

    var pinned: String? { source.flatMap { $0.id == SourceEntity.autoID ? nil : $0.id } }
}

@available(macOS 14.0, *)
struct RefreshIntent: AppIntent {
    static var title: LocalizedStringResource = "btn_refresh"
    static var isDiscoverable = false
    func perform() async throws -> some IntentResult {
        Shared.postRefresh()
        return .result()
    }
}

@available(macOS 14.0, *)
struct TrendViewIntent: AppIntent {
    static var title: LocalizedStringResource = "trends_view"
    static var isDiscoverable = false
    @Parameter(title: "trends_view")
    var view: String
    init() {}
    init(view: String) { self.view = view }
    func perform() async throws -> some IntentResult {
        Shared.setTrendView(view)
        return .result()
    }
}

@available(macOS 14.0, *)
struct ConfigurableProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> UsageEntry {
        UsageEntry(date: Date(), snapshot: Shared.snapshot(), pinned: nil, trendView: "weekly")
    }
    func snapshot(for configuration: SourceConfigIntent, in context: Context) async -> UsageEntry {
        UsageEntry(date: Date(), snapshot: Shared.snapshot(), pinned: configuration.pinned, trendView: Shared.trendView())
    }
    func timeline(for configuration: SourceConfigIntent, in context: Context) async -> Timeline<UsageEntry> {
        makeTimeline(pinned: configuration.pinned)
    }
}

@available(macOS 14.0, *)
struct ConfigurableWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: widgetKind, intent: SourceConfigIntent.self, provider: ConfigurableProvider()) { entry in
            WidgetRoot(entry: entry)
        }
        .configurationDisplayName("widget_gallery_name")
        .description("widget_gallery_desc")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - macOS 12–13: Notification Center, automatic source, no buttons

struct StaticProvider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry {
        UsageEntry(date: Date(), snapshot: Shared.snapshot(), pinned: nil, trendView: "weekly")
    }
    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        completion(placeholder(in: context))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        completion(makeTimeline(pinned: nil))
    }
}

struct StaticWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: widgetKind, provider: StaticProvider()) { entry in
            WidgetRoot(entry: entry)
        }
        .configurationDisplayName("widget_gallery_name")
        .description("widget_gallery_desc")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// WidgetBundleBuilder has no `if #available` before macOS 13: pick the bundle at launch.
@available(macOS 14.0, *)
struct ModernBundle: WidgetBundle {
    var body: some Widget { ConfigurableWidget() }
}

struct LegacyBundle: WidgetBundle {
    var body: some Widget { StaticWidget() }
}

@main
enum UsageMeterWidgets {
    static func main() {
        if #available(macOS 14.0, *) { ModernBundle.main() } else { LegacyBundle.main() }
    }
}
