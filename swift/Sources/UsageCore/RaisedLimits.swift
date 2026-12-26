import Foundation

// Temporarily raised limits ("2x") as claude.ai shows them on its usage page.
// The usage response says nothing about them (measured 25-12-2026): claude.ai
// reads a feature config from its start-up request. This mirrors its rules, so
// the app marks a limit exactly when claude.ai does, and nothing otherwise.

/// The feature config behind the mark: {rate, from, to, resetAt?, resetGrantId?}.
public let raisedLimitsFeature = "claudified_copper_tally"
/// Keys in the limits file: the config (null = none now), and when it was read.
public let raisedLimitsKey = "raised_limits"
public let raisedLimitsCheckedKey = "raised_limits_checked_at"
/// The start-up response is large and the config rarely changes.
let raisedLimitsMaxAge: TimeInterval = 3600

/// Feature names come hashed (djb2, as the request asks for).
public func featureKey(_ name: String) -> String {
    var h: UInt32 = 0
    for c in name.utf16 { h = (h &<< 5) &- h &+ UInt32(c) }
    return String(h)
}

/// The same request claude.ai makes at start-up; it carries the feature configs.
public func raisedLimitsPath(org: String) -> String {
    "/api/bootstrap/\(org)/app_start?statsig_hashing_algorithm=djb2&growthbook_format=sdk&include_system_prompts=false"
}

/// The config from the start-up response. Outer nil: not a start-up response
/// (keep what we had). Inner nil: no raised limits for this account.
public func raisedLimitsConfig(appStart: Any?) -> JSONObject?? {
    guard let root = appStart as? JSONObject,
          let book = (root["org_growthbook"] as? JSONObject) ?? (root["growthbook"] as? JSONObject),
          let features = book["features"] as? JSONObject else { return nil }
    guard let feature = features[featureKey(raisedLimitsFeature)] as? JSONObject else { return .some(nil) }
    let forced = (feature["rules"] as? [Any] ?? []).compactMap { $0 as? JSONObject }.first { $0.keys.contains("force") }
    let value = (forced.map { $0["force"] } ?? feature["defaultValue"]) as? JSONObject
    guard let value, RaisedLimits(value) != nil else { return .some(nil) }
    return .some(pick(value, ["rate", "from", "to", "resetAt", "resetGrantId"]))
}

/// Whether the config must be read (again): never read for this org, or old.
public func raisedLimitsDue(_ limits: JSONObject, now: Date) -> Bool {
    guard let checked = parseDate(string(limits, raisedLimitsCheckedKey)) else { return true }
    return abs(now.timeIntervalSince(checked)) >= raisedLimitsMaxAge
}

/// Every fetch writes a new limits file: take the config along, for the same org only.
public func carryingRaisedLimits(from old: JSONObject, into new: JSONObject) -> JSONObject {
    guard let org = new["org_id"] as? String, org == old["org_id"] as? String else { return new }
    var out = new
    for k in [raisedLimitsKey, raisedLimitsCheckedKey] { if let v = old[k] { out[k] = v } }
    return out
}

struct RaisedLimits {
    let rate: Double, from: Date, to: Date, resetAt: Date?, resetGrantId: String?

    init?(_ v: Any?) {
        guard let d = v as? JSONObject, let rate = jsonNumber(d["rate"]), rate > 1, rate <= 100,
              let from = parseDate(string(d, "from")), let to = parseDate(string(d, "to")) else { return nil }
        self.rate = rate; self.from = from; self.to = to
        resetAt = parseDate(string(d, "resetAt"))
        resetGrantId = d["resetGrantId"] as? String
    }

    /// "2", "1.5"
    var rateText: String { rate == rate.rounded() ? String(Int(rate)) : String(rate) }
}

public struct RaisedMark: Equatable {
    /// The higher limit covers only part of this window: "Up to 2x".
    public let upTo: Bool
    /// Where the usual limit lies in the raised one (%); only when all of the window is raised.
    public let usualPct: Double?
}

/// claude.ai's rule for one window (session or week), or nil for no mark.
func raisedMark(_ r: RaisedLimits, kind: WindowKind, limits: JSONObject, now: Date) -> RaisedMark? {
    guard kind == .session || kind == .weekly, now >= r.from, now < r.to else { return nil }
    let window = block(limits, kind == .session ? "five_hour" : "seven_day")
    let used = jsonNumber(window["utilization"]) ?? 0
    // A full window, or a full week, has nothing extra left
    guard used < 100, (jsonNumber(block(limits, "seven_day")["utilization"]) ?? 0) < 100 else { return nil }
    let length: TimeInterval = kind == .session ? sessionLength : week
    let reset = parseDate(string(window, "resets_at")).flatMap { $0 > now ? $0 : nil }
    // No session running: it would start now
    guard let end = reset ?? (kind == .session ? now + length : nil) else {
        guard used == 0 else { return nil }
        return RaisedMark(upTo: true, usualPct: nil)
    }
    var start = end - length
    if let at = r.resetAt, at <= now { start = max(start, at) }
    let past = end > r.to
    if start < r.from {
        // Began before the raise: only counts once the reset that came with it is
        // used or gone; claude.ai then says "up to".
        guard let id = r.resetGrantId, let list = grants(limits),
              block(limits, "cedar_ember")["ineligible_reason"] as? String != "unavailable" else { return nil }
        if let g = list.first(where: { $0["id"] as? String == id }) {
            if (jsonNumber(g["resets_left"]) ?? 0) > 0 || truthy(g["claimable"]) { return nil }
            return RaisedMark(upTo: past, usualPct: nil)
        }
        return RaisedMark(upTo: true, usualPct: nil)
    }
    return RaisedMark(upTo: past, usualPct: past ? nil : pyRound1(100 / r.rate))
}

let sessionLength: TimeInterval = 5 * 3600

/// How far a running session is: whole minutes and share (%) of its five hours.
func sessionProgress(_ w: UsageWindow?, now: Date) -> (minutes: Int, pct: Double)? {
    guard let w, w.kind == .session, let end = w.resetsAt, end > now, end - sessionLength <= now else { return nil }
    let done = now.timeIntervalSince(end - sessionLength)
    return (pyInt(done / 60), pyRound1(done / sessionLength * 100))
}

extension UsageFormatter {
    /// The session's mark for the widget, with the moment it stops being true.
    func widgetBoost(_ s: SourceSnapshot, limits: JSONObject) -> WidgetBoost? {
        guard let w = s.window(.session), let r = RaisedLimits(limits[raisedLimitsKey]),
              let m = raisedMark(r, kind: .session, limits: limits, now: now) else { return nil }
        let reset = w.resetsAt.flatMap { $0 > now ? $0 : nil }
        return WidgetBoost(rate: r.rateText, upTo: m.upTo, usualPct: m.usualPct, until: min(r.to, reset ?? r.to))
    }

    /// The card's extras for a source in Claude's format: the "2x" marks and where
    /// "now" is in each window. Everything null when there is nothing to say.
    func limitExtras(_ s: SourceSnapshot, limits: JSONObject, lang: String) -> JSONObject {
        var out: JSONObject = ["session_boost": NSNull(), "weekly_boost": NSNull(), "session_usual": NSNull(),
                               "session_elapsed": NSNull(), "session_now": NSNull(), "week_now": NSNull()]
        if let r = RaisedLimits(limits[raisedLimitsKey]) {
            func boost(_ kind: WindowKind) -> RaisedMark? {
                s.window(kind) == nil ? nil : raisedMark(r, kind: kind, limits: limits, now: now)
            }
            func chip(_ m: RaisedMark) -> JSONObject {
                let time = LocalParts(r.to, timeZone: timeZone).hhmm
                return ["text": strings.t(m.upTo ? "boost_up_to" : "boost", lang, ["rate": r.rateText]),
                        "tip": strings.t("boost_until", lang, ["when": "\(shortDate(isoString(r.to), lang)) \(time)"])]
            }
            if let m = boost(.session) {
                out["session_boost"] = chip(m)
                out["session_usual"] = m.usualPct ?? NSNull()
            }
            if let m = boost(.weekly) { out["weekly_boost"] = chip(m) }
        }
        if let p = sessionProgress(s.window(.session), now: now) {
            out["session_elapsed"] = p.pct
            out["session_now"] = p.minutes < 60
                ? strings.t("now_session_min", lang, ["m": p.minutes])
                : strings.t("now_session_hr", lang, ["h": p.minutes / 60, "m": p.minutes % 60])
        }
        if let end = s.window(.weekly)?.resetsAt, end > now, let wp = weekProgress(limits, now: now),
           let day = wp["day"], let days = wp["days"] {
            out["week_now"] = strings.t("now_week", lang, ["day": day, "days": days])
        }
        return out
    }
}
