// Usage Meter widget (taak 83): what the extension reads. It never fetches (sandboxed,
// no cookies, no ~/.claude): only the snapshot the app writes to the App Group.
import Foundation
import UsageCore
#if canImport(WidgetKit)
import WidgetKit
#endif

enum Shared {
    static let info = Bundle.main.infoDictionary ?? [:]
    static let groupID = info[appGroupInfoKey] as? String ?? ""
    static let scheme = info[urlSchemeInfoKey] as? String ?? "claudeusage"
    static let appBundleID = info[appBundleInfoKey] as? String ?? ""

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    static func snapshot() -> WidgetSnapshot? {
        guard let url = container?.appendingPathComponent(widgetSnapshotFile),
              let data = try? Data(contentsOf: url) else { return nil }
        return WidgetSnapshot.decode(data)
    }

    static let strings: Strings? = Bundle.main.url(forResource: "strings", withExtension: "json")
        .flatMap { try? Strings(contentsOf: $0) }

    static func t(_ key: String, _ lang: String, _ kw: [String: Any] = [:]) -> String {
        strings?.t(key, lang, kw) ?? key
    }

    /// The language the app last used; before any snapshot the Mac's own.
    static func lang(_ snap: WidgetSnapshot?) -> String {
        snap?.lang ?? languageFrom(Locale.preferredLanguages, defaultLang: strings?.defaultLang ?? "en")
    }

    // The widget's own choice (Weekly | Daily), shared by every placed widget.
    static func trendView() -> String {
        guard let url = container?.appendingPathComponent(widgetStateFile),
              let o = loadJSONObject(url)["trend_view"] as? String else { return "weekly" }
        return o == "daily" ? "daily" : "weekly"
    }

    static func setTrendView(_ view: String) {
        guard let url = container?.appendingPathComponent(widgetStateFile) else { return }
        try? saveJSONObject(["trend_view": view == "daily" ? "daily" : "weekly"], to: url)
    }

    static func url(_ path: String) -> URL { URL(string: "\(scheme)://\(path)")! }

    /// Ask the running app to fetch (it observes this Darwin notification).
    static func postRefresh() {
        let name = widgetRefreshNotification(appBundleID: appBundleID) as CFString
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(name), nil, nil, true)
    }
}
