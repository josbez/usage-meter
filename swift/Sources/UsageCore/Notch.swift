import CoreGraphics
import Foundation

// Notch view (taak 88), the pure part: where the notch is, what the closed notch
// shows, when it moves by itself, and when the menu bar takes over. The menu bar
// item stays the full-fledged fallback: no notch on any screen means the menu bar.

// MARK: - Tokens

/// The `--notch-*` tokens of dev/dashboard.html (docs/DESIGN.md, "Notch"), for the
/// closed notch, which is drawn natively. StressRampParityTests compares both.
public enum NotchToken {
    public static let bg: RGB = (0, 0, 0)
    public static let text: RGB = (242, 242, 242)      // --notch-text
    public static let muted: RGB = (171, 171, 176)     // --notch-muted
    public static let radiusClosed = 12.0
    public static let radiusOpen = 22.0
    public static let padOuter = 11.0
    public static let padInner = 7.0
    public static let gap = 6.0
    public static let ring = 16.0
    public static let ringStroke = 2.0
    public static let textClosed = 13.0
    public static let textMoment = 11.0
    public static let drop = 24.0
    public static let widthOne = 320.0
    public static let widthMore = 440.0
    public static let hoverDelay = 0.4
    public static let closeDelay = 0.3
    public static let openDuration = 0.25
    public static let momentDuration = 2.5
    public static let resetDuration = 3.0
    /// --stress-track: the ring's track is the ring colour at this share.
    public static let track = 0.30
}

// MARK: - Settings

public let displayChoices = ["menubar", "notch"]
public let notchColors = ["stress", "mono"]

public enum DisplayTarget: String { case menubar, notch }

/// Where the numbers show: the notch only when chosen and there is one now.
/// Lid closed, external screen only, macOS 11: the menu bar, by itself.
public func displayTarget(_ settings: JSONObject, hasNotch: Bool) -> DisplayTarget {
    settings["display"] as? String == "notch" && hasNotch ? .notch : .menubar
}

/// Other apps that live in the notch, by bundle id (checked in their Homebrew
/// cask or source, 21-12-2026; NotchNook left out: id not confirmed).
public let otherNotchApps: [String: String] = [
    "app.vibeisland.macos": "Vibe Island",
    "theboringteam.boringnotch": "Boring Notch",
    "com.monuk7735.mew.notch": "MewNotch",
]

// MARK: - Geometry (AppKit coordinates: origin bottom left)

public struct NotchGeometry: Equatable {
    public let screen: CGRect
    public let notch: CGRect

    /// nil without a notch: macOS then reports no areas beside it.
    public init?(screen: CGRect, left: CGRect?, right: CGRect?, safeTop: CGFloat) {
        guard let left, let right, safeTop > 0, right.minX > left.maxX else { return nil }
        self.screen = screen
        // The areas are relative to the screen on some systems and global on others;
        // only their widths are used, so both work.
        let x = screen.minX + left.width
        notch = CGRect(x: x, y: screen.maxY - safeTop, width: screen.width - left.width - right.width, height: safeTop)
        guard notch.width > 0 else { return nil }
    }

    /// Closed: a wing on each side of the notch, `drop` lower for a line below it.
    public func closed(left: CGFloat, right: CGFloat, drop: CGFloat = 0) -> CGRect {
        let l = min(left, notch.minX - screen.minX), r = min(right, screen.maxX - notch.maxX)
        return CGRect(x: notch.minX - l, y: notch.minY - drop, width: l + notch.width + r, height: notch.height + drop)
    }

    /// Open: centred under the notch, never narrower than `closedWidth`.
    public func open(width: CGFloat, closedWidth: CGFloat, height: CGFloat) -> CGRect {
        let w = min(max(width, closedWidth), screen.width)
        let x = min(max(notch.midX - w / 2, screen.minX), screen.maxX - w)
        let h = min(height, screen.height - notch.height)
        return CGRect(x: x, y: notch.minY - h, width: w, height: notch.height + h)
    }
}

// MARK: - Full screen

public struct ScreenWindow: Equatable {
    public let layer: Int
    public let bounds: CGRect   // CGWindowList coordinates: origin top left
    public init(layer: Int, bounds: CGRect) { self.layer = layer; self.bounds = bounds }
}

/// Whether a full-screen app covers this screen. There is no public API. A full-screen
/// window has exactly the frame of a zoomed one (measured on macOS 27: both start below
/// the menu bar), so size alone can't tell. What differs: a full-screen space has no
/// windows at desktop level (icons, Dock area). `desktopLevel` = kCGDesktopIconWindowLevel.
public func isFullScreen(_ windows: [ScreenWindow], screen: CGRect, menuBarHeight: CGFloat, desktopLevel: Int) -> Bool {
    let covering = windows.contains {
        $0.layer == 0 && $0.bounds.minX <= screen.minX + 1 && $0.bounds.maxX >= screen.maxX - 1
            && $0.bounds.maxY >= screen.maxY - 1 && $0.bounds.minY <= screen.minY + menuBarHeight + 2
    }
    // Split View: two windows side by side, neither covers the screen; the desktop is gone there too.
    let split = windows.filter {
        $0.layer == 0 && $0.bounds.intersects(screen) && $0.bounds.maxY >= screen.maxY - 1
            && $0.bounds.minY <= screen.minY + menuBarHeight + 2
    }.reduce(0) { $0 + $1.bounds.intersection(screen).width } >= screen.width - 40
    let desktop = windows.contains { $0.layer >= desktopLevel && $0.layer < 0 && $0.bounds.intersects(screen) }
    return (covering || split) && !desktop
}

// MARK: - What the closed notch shows

/// What the colour says. Mono replaces every tone but `muted` by white.
public enum NotchTone: Equatable {
    case stress(Int)
    case extra      // extra usage or credits being spent: --stress-mid, everywhere
    case neutral    // extra usage used up: nothing more to spend, not an error
    case muted      // old numbers

    public func rgb(mono: Bool) -> RGB {
        switch self {
        case .muted: return NotchToken.muted
        case .neutral: return NotchToken.text
        case .extra: return mono ? NotchToken.text : stressStops[1]
        case .stress(let p): return mono ? NotchToken.text : stressColor(Double(p))
        }
    }

    /// For the open notch (dashboard.html).
    var name: String {
        switch self {
        case .stress: return "stress"
        case .extra: return "extra"
        case .neutral: return "neutral"
        case .muted: return "muted"
        }
    }
}

public struct NotchContent: Equatable {
    public var sourceId: String?
    public var fraction: Double      // 0…1 of the ring
    public var face: String?         // the emoji instead of the ring
    public var main: String          // "26%"
    public var week: String          // " / 35%"
    public var timer: String         // "2h40m"
    public var tone: NotchTone
    public var label: String         // VoiceOver

    public init(sourceId: String?, fraction: Double, face: String?, main: String, week: String, timer: String,
                tone: NotchTone, label: String) {
        self.sourceId = sourceId; self.fraction = fraction; self.face = face; self.main = main
        self.week = week; self.timer = timer; self.tone = tone; self.label = label
    }
}

/// Claude's extra usage is what is being spent now: a plan limit is full, it is on and not used up.
func extraUsageActive(_ s: SourceSnapshot, now: Date) -> Bool {
    planLimitFull(s, now: now) && extraUsage(s).map { !$0.capReached } == true
}

extension UsageFormatter {
    func isStale(_ s: SourceSnapshot, settings: JSONObject) -> Bool {
        guard let f = s.fetchedAt else { return false }
        return now.timeIntervalSince(f) / 60 > Double(staleAfterMinutes(refresh: refreshMinutes(settings)))
    }

    public func notchTone(_ s: SourceSnapshot, settings: JSONObject) -> NotchTone {
        if isStale(s, settings: settings) { return .muted }
        if planLimitFull(s, now: now) {
            if let x = extraUsage(s) { return x.capReached ? .neutral : .extra }
            if paidCredits(s) != nil { return .extra }
        }
        return .stress(sourceSessionPct(s))
    }

    /// The source closest to a limit, the same choice as the menu bar's.
    public func notchContent(limits: JSONObject, others: [SourceSnapshot], settings: JSONObject, lang: String) -> NotchContent {
        let hidden = hiddenSources(settings)
        let available = availableSources(claude: claudeSnapshot(limits: limits, now: now), others: others, now: now, hidden: hidden)
        guard let s = tightestSource(visibleSources(available, hidden: hidden).filter(hasLimits), now: now) else {
            return NotchContent(sourceId: nil, fraction: 0, face: nil, main: noDataTitle, week: "", timer: "", tone: .neutral,
                                label: "\(strings.t("app_title", lang)), \(strings.t("source_none", lang))")
        }
        let style = settings["menubar_style"] as? String ?? "full"
        let main = mainWindow(s), pct = main.map { _ in sourceSessionPct(s) }
        let weekly = s.window(.weekly).map { pyInt(currentUtilization($0, now: now)) }
        let stale = isStale(s, settings: settings)
        let compact = main?.kind == .session ? resetCompact(main?.resetsAt.map(isoString) ?? "", lang) : "—"
        let emoji = settings["menubar_icon"] as? String == "emoji"
        return NotchContent(
            sourceId: s.source.id, fraction: Double(max(0, min(100, pct ?? 0))) / 100,
            face: emoji && pct != nil ? faceIcon(pct ?? 0, theme: faceTheme(settings)) : nil,
            main: style == "emoji" ? "" : pct.map { "\($0)%" } ?? noDataTitle,
            week: style == "full" ? weekly.map { " / \($0)%" } ?? "" : "",
            timer: style == "full" && !stale && compact != "—" ? compact : "",
            tone: notchTone(s, settings: settings), label: notchLabel(s, stale: stale, lang: lang))
    }

    /// "Claude, 41%, session · resets in 3h 02m, week 35%"
    func notchLabel(_ s: SourceSnapshot, stale: Bool, lang: String) -> String {
        var parts = [sourceName(s, lang)]
        if let w = mainWindow(s) {
            parts.append("\(sourceSessionPct(s))%")
            let kind = w.kind == .monthly ? "card_month" : "card_session"
            if let r = w.resetsAt, r > now {
                parts.append(strings.t(kind, lang, ["when": w.kind == .monthly ? shortDate(isoString(r), lang) : resetTime(isoString(r), lang)]))
            } else {
                parts.append(strings.t("\(kind)_plain", lang))
            }
        }
        if let w = s.window(.weekly) { parts.append(strings.t("notch_week_plain", lang, ["pct": pyInt(currentUtilization(w, now: now))])) }
        if stale, let f = s.fetchedAt { parts.append(strings.t("card_updated", lang, ["when": ageText(f, lang)])) }
        return parts.joined(separator: ", ")
    }

    /// What `updateNotch()` in dashboard.html gets: the popover's own cards, plus each one's tone.
    public func notchData(limits: JSONObject, others: [SourceSnapshot], settings: JSONObject, state: AppState, lang: String) -> JSONObject {
        let hidden = hiddenSources(settings)
        let available = availableSources(claude: claudeSnapshot(limits: limits, now: now), others: others, now: now, hidden: hidden)
        var cards = visibleSources(available, hidden: hidden).map { s -> JSONObject in
            var card = sourceCard(s, settings: settings, lang: lang, claudeLimits: usesClaudeFormat(s) ? s.extras : nil)
            card["tone"] = isPayPerUse(s) ? "none" : notchTone(s, settings: settings).name
            return card
        }
        if cards.isEmpty {
            var empty = emptySourceCard(state: state, lang: lang)
            empty["tone"] = "none"
            cards = [empty]
        }
        return ["sources": cards, "mono": settings["notch_color"] as? String == "mono",
                "lang": lang, "i18n": strings.table[lang] ?? [:]]
    }
}

// MARK: - Moments: the few times the notch moves by itself

public struct NotchMoment: Equatable {
    public enum Kind: Equatable { case threshold, full, extraStarted, capReached, reset }
    public let kind: Kind
    /// Names of the sources it is about (several only for a reset).
    public var names: [String]
    public var text: String
    public let tone: NotchTone
    public init(kind: Kind, names: [String], text: String, tone: NotchTone) {
        self.kind = kind; self.names = names; self.text = text; self.tone = tone
    }
    /// A reset says its line below the notch; the rest slides out to the right.
    public var isDrop: Bool { kind == .reset }
    public var duration: TimeInterval { isDrop ? NotchToken.resetDuration : NotchToken.momentDuration }
}

/// A notification of this fetch, whichever path it came from.
public struct NotchAlert: Equatable {
    public let window: WindowKind
    public let threshold: Int?   // nil: the limit has reset
    public init(window: WindowKind, threshold: Int?) { self.window = window; self.threshold = threshold }
    public init(_ a: SourceAlert) { self.init(window: a.window, threshold: a.threshold) }
    public init(_ n: LimitNotification) { self.init(window: n.limit == "seven_day" ? .weekly : .session, threshold: n.threshold) }
}

/// Remembers the last fetch per source, so a moment only follows a change the app saw
/// happen: never on start, never twice.
public struct NotchMoments {
    private var last: [String: SourceSnapshot] = [:]
    private var extraAnnounced: Set<String> = []
    public init() {}

    /// The moments due after a fetch. `alerts`: the notifications of this same fetch.
    /// Call it for every fetch, also while moments are off, so nothing is replayed later.
    public mutating func after(_ s: SourceSnapshot, alerts: [NotchAlert], shownId: String?,
                               formatter f: UsageFormatter, lang: String) -> [NotchMoment] {
        let id = s.source.id, now = f.now, name = f.sourceName(s, lang)
        let before = last[id]
        last[id] = s
        defer { if !planLimitFull(s, now: now) { extraAnnounced.remove(id) } }

        // Extra usage says more than "100%": it goes first and alone.
        if let x = extraUsage(s) {
            if x.capReached {
                extraAnnounced.insert(id)
                if let b = before, extraUsage(b)?.capReached == false {
                    return [moment(.capReached, name, f.strings.t("breakdown_cap_reached", lang), .neutral, own: id == shownId)]
                }
            } else if extraUsageActive(s, now: now), !extraAnnounced.contains(id) {
                guard let b = before else {
                    extraAnnounced.insert(id)   // already running when the app started
                    return []
                }
                if let was = extraUsage(b)?.used.amountMinor, x.used.amountMinor > was {
                    extraAnnounced.insert(id)
                    let used = formatMoney(x.used, lang: lang)
                    let amount = x.cap.map { f.strings.t("breakdown_amount", lang, ["used": used, "cap": formatMoney($0, lang: lang)]) } ?? used
                    return [moment(.extraStarted, name, f.strings.t("notch_extra", lang, ["amount": amount]), .extra, own: id == shownId)]
                }
            }
        }

        var out: [NotchMoment] = []
        for kind in [WindowKind.session, .weekly] {
            guard let w = s.window(kind) else { continue }
            let pct = pyInt(currentUtilization(w, now: now))
            let crossed = alerts.contains { $0.window == kind && $0.threshold != nil }
            let filled = pct >= 100 && before?.window(kind).map { currentUtilization($0, now: now) < 100 } == true
            guard crossed || filled else { continue }
            let when = w.resetsAt.flatMap { $0 > now ? f.resetTime(isoString($0), lang) : nil }
            let text: String
            if id != shownId {
                text = "\(name) " + (kind == .weekly ? f.strings.t("notch_week_plain", lang, ["pct": pct]) : "\(pct)%")
            } else if let when {
                text = f.strings.t(kind == .weekly ? "notch_week" : "notch_session", lang, ["pct": pct, "when": when])
            } else {
                text = kind == .weekly ? f.strings.t("notch_week_plain", lang, ["pct": pct]) : "\(pct)%"
            }
            out.append(NotchMoment(kind: pct >= 100 ? .full : .threshold, names: [name], text: text, tone: .stress(pct)))
        }
        if out.isEmpty, alerts.contains(where: { $0.threshold == nil }) {
            out.append(resetMoment([name], f, lang))
        }
        return out
    }

    private func moment(_ kind: NotchMoment.Kind, _ name: String, _ text: String, _ tone: NotchTone, own: Bool) -> NotchMoment {
        NotchMoment(kind: kind, names: [name], text: own ? text : "\(name): \(text)", tone: tone)
    }
}

func resetMoment(_ names: [String], _ f: UsageFormatter, _ lang: String) -> NotchMoment {
    NotchMoment(kind: .reset, names: names, text: f.strings.t("notch_reset", lang, ["source": names.joined(separator: ", ")]), tone: .stress(0))
}

/// Adds a moment to the ones waiting. Resets of several sources become one line.
public func queueMoment(_ m: NotchMoment, in queue: [NotchMoment], formatter: UsageFormatter, lang: String) -> [NotchMoment] {
    guard m.kind == .reset, let i = queue.firstIndex(where: { $0.kind == .reset }) else { return queue + [m] }
    var out = queue
    out[i] = resetMoment(queue[i].names + m.names.filter { !queue[i].names.contains($0) }, formatter, lang)
    return out
}
