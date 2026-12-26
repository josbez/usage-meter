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
    /// Below this session % the closed notch has no colour (taak 90).
    public static let calmBelow = 50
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
    public static let width = 480.0          // open; closed is as narrow as its text
    public static let hoverDelay = 0.4
    public static let closeDelay = 0.3
    public static let openDuration = 0.25
    public static let momentDuration = 2.5
    public static let resetDuration = 3.0
    /// The shape moves on springs (taak 89): seconds per swing, and how much of the swing
    /// is damped (1 = no overshoot). Growing bounces a little, shrinking never does: it
    /// would dip into the menu bar. The width leads when growing.
    public static let springOpenResponse = 0.40
    public static let springOpenDamping = 0.74
    public static let springCloseResponse = 0.30
    public static let springCloseDamping = 1.0
    public static let springWidthResponse = 0.30
    public static let springWidthDamping = 0.80
    /// Past its target the shape goes at most this far, softly.
    public static let overshootMax = 10.0
    /// While moving, the top corners flare up to this much beyond the radius, like a drop
    /// from the edge. At rest top and bottom radius are the same.
    public static let flareExtra = 8.0
    public static let flareGain = 0.005      // extra radius per pt/s of vertical speed
    public static let flareEase = 0.06       // seconds the flare takes to follow the speed
    /// The radius is the open one from this far below the menu bar, so a taller page
    /// (a source's detail) never makes the corners jump.
    public static let radiusSpan = 120.0
    /// Fastest fade of the page: a whole fade takes at least this long, also when a move
    /// turns around halfway.
    public static let contentFade = 0.12
    /// The page sinks in from this far above.
    public static let contentLift = 6.0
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

    /// Closed: how far it reaches beside the camera. With room both sides are as wide as the
    /// wider one, so the middle is the camera. macOS fills the menu bar with icons right up to
    /// the camera, so the right side gives way (taak 105): first only as wide as the timer,
    /// then gone, as Apple drops the trailing side of a Live Activity.
    /// `left`, `right`: what the content needs. `room`: free points right of the camera, nil:
    /// not known, so nothing is covered. `line`: a moment's text below, which has to fit too.
    public func closedWings(left: CGFloat, right: CGFloat, room: CGFloat?, line: CGFloat = 0) -> NotchWings {
        let room = room ?? 0, corner = CGFloat(NotchToken.radiusClosed), wide = max(left, right)
        var w: NotchWings
        if room < -notch.width {
            w = NotchWings(left: 0, right: 0, numbers: false, timer: false)   // "«" opened: icons on the left too
        } else if room >= wide + corner {
            w = NotchWings(left: wide, right: wide, numbers: true, timer: right > 0)
        } else if right > 0, room >= right + corner {
            w = NotchWings(left: left, right: right, numbers: true, timer: true)
        } else {
            w = NotchWings(left: left, right: 0, numbers: true, timer: false)
        }
        let half = min((line - notch.width) / 2, screen.maxX - notch.maxX, notch.minX - screen.minX)
        w.left = max(w.left, half)
        w.right = max(w.right, half)
        return w
    }

    /// Free points right of the camera. `item`: the frame of an own empty menu bar item, the
    /// leftmost of all, on `itemScreen`: the bar of whichever screen is active has the same
    /// icons, so only the distance to the right edge counts. nil: macOS doesn't show the item,
    /// so the bar is full.
    public func roomRight(item: CGRect?, itemScreen: CGRect?) -> CGFloat? {
        guard let item, let itemScreen else { return nil }
        return screen.maxX - notch.maxX - (itemScreen.maxX - item.maxX)
    }

    /// Open: the page's width, never narrower than closed. Grows equally to both sides.
    public func openWidth(closed: CGFloat) -> CGFloat { min(max(CGFloat(NotchToken.width), closed), screen.width) }

    /// `below`: what hangs under the menu bar (nothing, a moment's line, the open page).
    /// `shift`: how far the middle is from the camera's.
    public func frame(width: CGFloat, below: CGFloat = 0, shift: CGFloat = 0) -> CGRect {
        let h = min(below, screen.height - notch.height)
        return CGRect(x: notch.midX + shift - width / 2, y: notch.minY - h, width: width, height: notch.height + h)
    }
}

/// The closed notch beside the camera.
public struct NotchWings: Equatable {
    public var left: CGFloat, right: CGFloat
    /// Whether the ring with its numbers, and the timer, have a place.
    public let numbers: Bool, timer: Bool

    public init(left: CGFloat, right: CGFloat, numbers: Bool, timer: Bool) {
        self.left = left; self.right = right; self.numbers = numbers; self.timer = timer
    }
    public var shift: CGFloat { (right - left) / 2 }

    /// Whether one of the sides has to get narrower: then an icon wants the place now.
    public func givesWay(to other: NotchWings) -> Bool { other.left < left || other.right < right }
}

// MARK: - Shape and motion (taak 89, 91)

/// The black shape: bottom corners round, and at the top the same radius bent outwards,
/// so the shape flows into the screen's top edge. `body`: the part below those top
/// corners, its maxY is the top of the screen. Origin bottom left. Wider than `body` by
/// `flare` (at rest: `radius`) on each side at the very top; `flareRight` when the right
/// side differs (0: it ends at the camera, so nothing lies over the icon beside it).
public func notchShape(body: CGRect, radius: CGFloat, flare: CGFloat? = nil, flareRight: CGFloat? = nil) -> CGPath {
    let r = max(0, min(radius, body.height / 2, body.width / 2))
    let f = max(0, min(flare ?? radius, body.height - r))
    let g = max(0, min(flareRight ?? f, body.height - r))
    let x0 = body.minX, x1 = body.maxX, y0 = body.minY, top = body.maxY
    let p = CGMutablePath()
    p.move(to: CGPoint(x: x0 - f, y: top))
    p.addArc(center: CGPoint(x: x0 - f, y: top - f), radius: f, startAngle: .pi / 2, endAngle: 0, clockwise: true)
    p.addLine(to: CGPoint(x: x0, y: y0 + r))
    p.addArc(center: CGPoint(x: x0 + r, y: y0 + r), radius: r, startAngle: .pi, endAngle: 3 * .pi / 2, clockwise: false)
    p.addLine(to: CGPoint(x: x1 - r, y: y0))
    p.addArc(center: CGPoint(x: x1 - r, y: y0 + r), radius: r, startAngle: 3 * .pi / 2, endAngle: 2 * .pi, clockwise: false)
    p.addLine(to: CGPoint(x: x1, y: top - g))
    p.addArc(center: CGPoint(x: x1 + g, y: top - g), radius: g, startAngle: .pi, endAngle: .pi / 2, clockwise: true)
    p.closeSubpath()
    return p
}

public struct NotchSpring: Equatable {
    public let response: Double
    public let damping: Double
    public init(response: Double, damping: Double) { self.response = response; self.damping = damping }

    public static let open = NotchSpring(response: NotchToken.springOpenResponse, damping: NotchToken.springOpenDamping)
    public static let close = NotchSpring(response: NotchToken.springCloseResponse, damping: NotchToken.springCloseDamping)
    public static let width = NotchSpring(response: NotchToken.springWidthResponse, damping: NotchToken.springWidthDamping)

    /// The share of a move it goes past its target, at most.
    public var overshoot: Double { damping >= 1 ? 0 : exp(-damping * .pi / (1 - damping * damping).squareRoot()) }
}

/// What the eye sees of a value on a spring: past its target it slows down softly and
/// never goes further than `NotchToken.overshootMax`.
public func softOvershoot(_ value: Double, target: Double, from start: Double) -> Double {
    let past = start <= target ? value - target : target - value
    guard past > 0 else { return value }
    let m = NotchToken.overshootMax, shown = m * tanh(past / m)
    return start <= target ? target + shown : target - shown
}

/// The radius follows the height: closed radius at the closed height, open radius at
/// the open height, in between in proportion.
public func notchRadius(below: Double, closedBelow: Double, openBelow: Double) -> Double {
    let span = min(openBelow - closedBelow, NotchToken.radiusSpan)
    let t = span > 0 ? min(max((below - closedBelow) / span, 0), 1) : 0
    return NotchToken.radiusClosed + (NotchToken.radiusOpen - NotchToken.radiusClosed) * t
}

/// How far the page is shown, from how far the shape has grown (`progress` 0 closed,
/// 1 open). Opening it comes late, so it lands with the shape; closing it is gone
/// before half. Only ever further in the direction of the move, so a resize while
/// open never makes it flicker, and never faster than `NotchToken.contentFade`, so a
/// move that turns around halfway doesn't make it jump.
public func contentAlpha(progress: Double, opening: Bool, now: Double, dt: Double) -> Double {
    let p = min(max(progress, 0), 1)
    let target = opening ? max(now, min(max((p - 0.3) / 0.5, 0), 1)) : min(now, min(max((p - 0.5) / 0.4, 0), 1))
    let step = dt / NotchToken.contentFade
    return now + min(max(target - now, -step), step)
}

/// One number on a spring. Steps of at most 1/240 s, so a late frame stays stable.
public struct SpringValue: Equatable {
    public var value: Double
    public var velocity = 0.0
    public var target: Double
    public init(_ value: Double) { self.value = value; target = value }

    public var isSettled: Bool { abs(value - target) < 0.25 && abs(velocity) < 4 }

    public mutating func step(_ dt: Double, _ spring: NotchSpring) {
        let k = pow(2 * .pi / spring.response, 2), c = 4 * .pi * spring.damping / spring.response
        var left = dt
        while left > 0 {
            let h = min(left, 1.0 / 240)
            velocity += (-k * (value - target) - c * velocity) * h
            value += velocity * h
            left -= h
        }
    }

    public mutating func snap() { value = target; velocity = 0 }
}

// MARK: - Full screen

public struct ScreenWindow: Equatable {
    public let layer: Int
    public let bounds: CGRect   // CGWindowList coordinates: origin top left
    public init(layer: Int, bounds: CGRect) { self.layer = layer; self.bounds = bounds }
}

/// Whether a full-screen app covers this screen. There is no public API. A full-screen
/// window has exactly the frame of a zoomed one (measured on macOS 27: both start below
/// the menu bar), so size alone can't tell. What differs: a window of our own that may not
/// join full-screen spaces (`.fullScreenNone`) is on screen everywhere else.
/// `markerVisible`: whether that window is on screen. Finder's desktop window is no use:
/// it is gone too with desktop icons off or while Finder restarts.
public func isFullScreen(_ windows: [ScreenWindow], screen: CGRect, menuBarHeight: CGFloat, markerVisible: Bool) -> Bool {
    guard !markerVisible else { return false }
    let covering = windows.contains {
        $0.layer == 0 && $0.bounds.minX <= screen.minX + 1 && $0.bounds.maxX >= screen.maxX - 1
            && $0.bounds.maxY >= screen.maxY - 1 && $0.bounds.minY <= screen.minY + menuBarHeight + 2
    }
    // Split View: two windows side by side, neither covers the screen; it is a full-screen space too.
    let split = windows.filter {
        $0.layer == 0 && $0.bounds.intersects(screen) && $0.bounds.maxY >= screen.maxY - 1
            && $0.bounds.minY <= screen.minY + menuBarHeight + 2
    }.reduce(0) { $0 + $1.bounds.intersection(screen).width } >= screen.width - 40
    return covering || split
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

    /// Ring and number of the closed notch: grey while there is plenty left, the stress
    /// colour from `NotchToken.calmBelow` on. The open notch and moments always use `rgb`.
    public func closedRGB(mono: Bool) -> RGB {
        if case .stress(let p) = self, !mono, p < NotchToken.calmBelow { return NotchToken.muted }
        return rgb(mono: mono)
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
        UsageCore.isStale(s.fetchedAt, now: now, after: staleAfterMinutes(refresh: refreshMinutes(settings)))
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
        guard let s = tightestSource(visibleSources(available, hidden: hidden).filter(hasLimits), now: now,
                                     staleAfter: staleAfterMinutes(refresh: refreshMinutes(settings))) else {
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
            face: emoji && pct != nil ? faceIcon(pct ?? 0, theme: faceTheme(settings, lang: lang)) : nil,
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
    public var duration: TimeInterval { kind == .reset ? NotchToken.resetDuration : NotchToken.momentDuration }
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
