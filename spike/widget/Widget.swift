// Spike 83a: smallest WidgetKit extension. Reads one text from the App Group.
import WidgetKit
import SwiftUI
import AppIntents

let groupID = Bundle.main.object(forInfoDictionaryKey: "UMAppGroup") as? String ?? ""

struct Entry: TimelineEntry { let date: Date; let text: String }

struct Provider: TimelineProvider {
    func read() -> String {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("widget.json"),
              let data = try? Data(contentsOf: url),
              let s = String(data: data, encoding: .utf8) else { return "no snapshot" }
        return s
    }
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), text: "…") }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: Date(), text: read())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: Date(), text: read())], policy: .never))
    }
}

// Spike question 6: a button in the widget that runs code (macOS 14+).
@available(macOS 14.0, *)
struct TapIntent: AppIntent {
    static var title: LocalizedStringResource = "Refresh"
    func perform() async throws -> some IntentResult {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("widget.json") {
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            try? Data("tapped \(f.string(from: Date()))".utf8).write(to: url, options: .atomic)
        }
        return .result()
    }
}

struct TapButton: View {
    var body: some View {
        if #available(macOS 14.0, *) {
            Button(intent: TapIntent()) { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
        }
    }
}

struct SpikeView: View {
    let entry: Entry
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text("Usage Meter").font(.headline); Spacer(); TapButton() }
            Text(entry.text).font(.caption).lineLimit(4)
            Text(entry.date, style: .time).font(.caption2).foregroundColor(.secondary)
        }
        .padding()
    }
}

struct SpikeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UsageMeterSpike", provider: Provider()) { SpikeView(entry: $0) }
            .configurationDisplayName("Usage Meter spike")
            .description("Spike 83a")
            .supportedFamilies([.systemSmall])
    }
}

@main
struct SpikeBundle: WidgetBundle {
    var body: some Widget { SpikeWidget() }
}
