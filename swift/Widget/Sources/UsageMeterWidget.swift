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
    let state: WidgetState
}

/// One timeline from one snapshot: countdowns, a passed reset and going stale
/// are timeline entries (widgetTimelineDates); the app reloads after each fetch.
func makeTimeline(pinned: String?) -> Timeline<UsageEntry> {
    let snap = Shared.snapshot(), state = Shared.state(), now = Date()
    let quick = state.justClicked(now: now)
    let dates = ((snap.map { widgetTimelineDates($0, from: now, quick: quick) } ?? [now])
        + [state.refreshDimEnd].compactMap { $0 }.filter { $0 > now }).sorted()
    return Timeline(entries: dates.map { UsageEntry(date: $0, snapshot: snap, pinned: pinned, state: state) },
                    policy: .after(now + (quick ? 15 * 60 : widgetCountdownHorizon)))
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
        Shared.click { $0.refreshedAt = Date() }
        Shared.postRefresh()
        return .result()
    }
}

/// Weekly | Daily: each button carries its own view. (Not a Toggle with a SetValueIntent:
/// macOS ran it without a value, LNActionExecutorErrorDomain 2010, so only the knob moved.)
@available(macOS 14.0, *)
struct TrendViewIntent: AppIntent {
    static var title: LocalizedStringResource = "trends_view"
    static var isDiscoverable = false
    @Parameter(title: "trends_view")
    var view: String
    init() {}
    init(view: String) { self.view = view }
    func perform() async throws -> some IntentResult {
        let v = view
        Shared.click { $0.trendView = v == "daily" ? "daily" : "weekly" }
        return .result()
    }
}

/// A source in the trend header (two sources with history stand next to each other).
@available(macOS 14.0, *)
struct TrendSourceIntent: AppIntent {
    static var title: LocalizedStringResource = "widget_param_source"
    static var isDiscoverable = false
    @Parameter(title: "widget_param_source")
    var source: String
    /// The "Edit Widget" choice this one was made under ("auto" or a source id)
    @Parameter(title: "widget_param_source")
    var configured: String
    init() {}
    init(source: String, configured: String) { self.source = source; self.configured = configured }
    func perform() async throws -> some IntentResult {
        let (id, under) = (source, configured)
        Shared.click { $0.trendSource = id; $0.trendSourceFor = under }
        return .result()
    }
}

@available(macOS 14.0, *)
struct ConfigurableProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> UsageEntry {
        UsageEntry(date: Date(), snapshot: Shared.snapshot(), pinned: nil, state: Shared.state())
    }
    func snapshot(for configuration: SourceConfigIntent, in context: Context) async -> UsageEntry {
        UsageEntry(date: Date(), snapshot: Shared.snapshot(), pinned: configuration.pinned, state: Shared.state())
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
        UsageEntry(date: Date(), snapshot: Shared.snapshot(), pinned: nil, state: Shared.state())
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
