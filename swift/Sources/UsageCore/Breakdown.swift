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
        // Lives in the week strip: no week, no strip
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
        var out: JSONObject = ["models": models, "shares": shares, "extra": NSNull(), "credits": NSNull(), "active": NSNull()]
        let full = planLimitFull(s, now: now)
        if let x = extraUsage(s) {
            let used = formatMoney(x.used, lang: lang)
            let cap: Any = x.cap.map { formatMoney($0, lang: lang) } ?? NSNull()
            let pct: Any = x.percent.map { min(max($0, 0), 100) } ?? NSNull()
            out["extra"] = ["used": used, "cap": cap, "pct": pct, "reached": x.capReached]
            if full && !x.capReached { out["active"] = ["kind": "extra", "used": used, "cap": cap, "pct": pct] }
        }
        if let c = paidCredits(s) {
            let balance: Any = c.balance ?? NSNull()
            out["credits"] = ["balance": balance, "unlimited": c.unlimited]
            if full { out["active"] = ["kind": "credits", "balance": balance, "unlimited": c.unlimited] }
        }
        if models.isEmpty && shares.isEmpty && out["extra"] is NSNull && out["credits"] is NSNull { return nil }
        return out
    }
}

// MARK: - Extra usage (Claude) and paid credits (Codex), taak 37

/// Codex snapshot extras key: `{has_credits, unlimited, balance}`.
public let codexCreditsKey = "credits"

/// An amount as the API sends it: minor units with an exponent (`3719`, 2 = 37.19).
public struct Money: Equatable {
    public let amountMinor: Int
    public let exponent: Int
    public let currency: String
}

/// "€37.19" (en) / "€ 37,19" (nl). Fixed locales, so the format never depends on the Mac.
public func formatMoney(_ m: Money, lang: String) -> String {
    let f = NumberFormatter()
    f.numberStyle = .currency
    f.locale = Locale(identifier: lang == "nl" ? "nl_NL" : "en_US")
    f.currencyCode = m.currency
    f.minimumFractionDigits = max(m.exponent, 0)
    f.maximumFractionDigits = max(m.exponent, 0)
    let value = Double(m.amountMinor) / pow(10, Double(m.exponent))
    return f.string(from: NSNumber(value: value)) ?? "\(m.currency) \(value)"
}

public struct ExtraUsage: Equatable {
    public let used: Money
    public let cap: Money?
    /// 0–100, the source's own when it gives one.
    public let percent: Double?
    public let capReached: Bool
}

func money(_ v: Any?) -> Money? {
    guard let o = v as? JSONObject, let a = jsonInt(o["amount_minor"]), let e = jsonInt(o["exponent"]),
          let c = o["currency"] as? String, !c.isEmpty else { return nil }
    return Money(amountMinor: a, exponent: e, currency: c)
}

/// Claude's extra usage, only when it is switched on: `spend` first, else `extra_usage`.
public func extraUsage(_ s: SourceSnapshot) -> ExtraUsage? {
    guard usesClaudeFormat(s) else { return nil }
    let legacy = s.extras["extra_usage"] as? JSONObject
    let reached = truthy(legacy?["spend_limit_reached"])
    if let spend = s.extras["spend"] as? JSONObject {
        guard truthy(spend["enabled"]) else { return nil }
        if let used = money(spend["used"]) {
            return ExtraUsage(used: used, cap: money(spend["limit"]), percent: jsonNumber(spend["percent"]), capReached: reached)
        }
    }
    guard let e = legacy, truthy(e["is_enabled"]), let used = jsonInt(e["used_credits"]),
          let currency = e["currency"] as? String, !currency.isEmpty else { return nil }
    let exponent = jsonInt(e["decimal_places"]) ?? 2
    let cap = jsonInt(e["monthly_limit"]).map { Money(amountMinor: $0, exponent: exponent, currency: currency) }
    return ExtraUsage(used: Money(amountMinor: used, exponent: exponent, currency: currency), cap: cap,
                      percent: jsonNumber(e["utilization"]), capReached: reached)
}

public struct PaidCredits: Equatable {
    public let unlimited: Bool
    /// As Codex sends it (a count, no maximum); nil when unknown.
    public let balance: String?
}

/// Codex's paid credits, only when the account has some.
public func paidCredits(_ s: SourceSnapshot) -> PaidCredits? {
    guard let c = s.extras[codexCreditsKey] as? JSONObject, truthy(c["has_credits"]) else { return nil }
    return PaidCredits(unlimited: truthy(c["unlimited"]), balance: c["balance"] as? String)
}

/// A plan limit is used up now, so extra usage or credits are what is being spent.
/// No source says so directly; this is the documented rule (credits cover you when
/// you hit your plan limits).
public func planLimitFull(_ s: SourceSnapshot, now: Date) -> Bool {
    [s.window(.session), s.window(.weekly)].compactMap { $0 }.contains { currentUtilization($0, now: now) >= 100 }
}
