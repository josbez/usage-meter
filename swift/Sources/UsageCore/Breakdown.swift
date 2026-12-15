import Foundation

// Week strip that expands (taak 36): what a source's week consists of, only as
// far as the source says so. Two kinds, never mixed up:
// - models: a limit of its own per model (Claude's per-model weekly windows on
//   plans that have them, Codex's extra limit ids), shown like the week itself;
// - shares: Claude's split of this week's use per product (`seven_day_breakdown`),
//   each a share of the use (together 100), not of the limit.
// A source that reports neither (Cursor, Codex on Plus today) gets no breakdown.

/// Settings key: ids of the sources whose week strip is expanded.
public let breakdownOpenKey = "breakdown_open"

public func breakdownOpen(_ settings: JSONObject) -> Set<String> {
    Set((settings[breakdownOpenKey] as? [Any] ?? []).compactMap { $0 as? String })
}

/// The open set after the user expands or collapses one strip.
public func settingBreakdownOpen(_ open: Set<String>, id: String, isOpen: Bool) -> Set<String> {
    var out = open
    if isOpen { out.insert(id) } else { out.remove(id) }
    return out
}

/// Claude's per-model weekly windows and the name users know the model by.
let claudeModelWindows: [(key: String, name: String)] = [("seven_day_opus", "Opus"), ("seven_day_sonnet", "Sonnet")]

public struct ModelLimit: Equatable {
    public let name: String
    public let utilization: Double
    public let resetsAt: Date?
}

public struct UsageShare: Equatable {
    public let key: String
    public let name: String
    /// Share of this week's use, 0–100.
    public let percent: Int
    /// The same share as a part of the weekly limit, when it can be known.
    public let percentOfLimit: Int?
}

/// Model limits a snapshot carries, in the source's order.
public func modelLimits(_ s: SourceSnapshot) -> [ModelLimit] {
    if usesClaudeFormat(s) {
        return claudeModelWindows.compactMap { m in
            s.windows.first { $0.id == m.key }.map { ModelLimit(name: m.name, utilization: $0.utilization, resetsAt: $0.resetsAt) }
        }
    }
    return s.windows.filter { $0.kind == .other && $0.label != nil }
        .map { ModelLimit(name: $0.label!, utilization: $0.utilization, resetsAt: $0.resetsAt) }
}

/// Claude's split of this week's use per product: shares above 0, largest
/// first. A row without a key, name or percentage is skipped (and listed in
/// `unknown` for the log), never filled in.
public func usageShares(_ s: SourceSnapshot) -> (shares: [UsageShare], unknown: [String]) {
    guard usesClaudeFormat(s), let bd = s.extras["seven_day_breakdown"] as? JSONObject,
          let rows = bd["rows"] as? [Any] else { return ([], []) }
    let weekly = s.window(.weekly)?.utilization
    var out: [UsageShare] = []
    var unknown: [String] = []
    for row in rows {
        guard let r = row as? JSONObject, let key = r["key"] as? String, !key.isEmpty,
              let name = (r["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              let pct = jsonNumber(r["percent"]) else {
            unknown.append("breakdown row without key, display_name or percent")
            continue
        }
        let percent = pyInt(min(max(pct, 0), 100))
        guard percent > 0 else { continue }
        // The API's own share of the limit when it gives one; else from the week
        let ofLimit = jsonNumber(r["percent_of_limit"]).map { pyInt($0) }
            ?? weekly.map { pyInt(Double(percent) * $0 / 100) }
        out.append(UsageShare(key: key, name: name, percent: percent, percentOfLimit: ofLimit))
    }
    return (out.sorted { $0.percent > $1.percent }, unknown)
}

extension UsageFormatter {
    /// The card's breakdown for the popover, or nil when the source reports
    /// nothing to split the week into (then the strip has no chevron).
    public func weekBreakdown(_ s: SourceSnapshot, lang: String) -> JSONObject? {
        guard s.window(.weekly) != nil else { return nil }
        let models: [JSONObject] = modelLimits(s).map { m in
            let reset: Any = m.resetsAt.flatMap { $0 > now ? resetTime(isoString($0), lang) : nil } ?? NSNull()
            return ["name": m.name,
                    "pct": pyInt(min(max(currentUtilization(UsageWindow(id: "", kind: .other, utilization: m.utilization,
                                                                         resetsAt: m.resetsAt), now: now), 0), 100)),
                    "reset": reset]
        }
        let shares: [JSONObject] = usageShares(s).shares.map {
            ["name": $0.name, "pct": $0.percent, "of_limit": $0.percentOfLimit.map { $0 as Any } ?? NSNull()]
        }
        if models.isEmpty && shares.isEmpty { return nil }
        return ["models": models, "shares": shares]
    }
}
