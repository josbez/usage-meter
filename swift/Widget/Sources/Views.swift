import AppIntents
import SwiftUI
import UsageCore
import WidgetKit

// Layout and colours: docs/DESIGN.md § Widget and the tokens in dev/dashboard.html.
// Canvas "Widget · taak 83", boards W1–W10.

// MARK: - Tokens

struct Tokens {
    let dark: Bool
    /// False on a tinted desktop (accented, vibrant): colour falls away, opacity carries.
    let fullColor: Bool

    static func rgb(_ c: RGB) -> Color { Color(red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255) }
    static func hex(_ v: Int) -> Color { rgb((v >> 16 & 0xFF, v >> 8 & 0xFF, v & 0xFF)) }

    var cardBg: Color { Self.rgb(dark ? widgetCardDark : widgetCardLight) }       // --card-bg
    var text: Color { fullColor ? Self.hex(dark ? 0xF2F2F2 : 0x1A1A1A) : .primary } // --text
    var muted: Color { fullColor ? Self.hex(dark ? 0xABABB0 : 0x636366) : .secondary } // --muted
    var track: Color { fullColor ? Self.hex(dark ? 0x3A3A3C : 0xEAEAEA) : Color.primary.opacity(0.25) } // --track
    var accentBlue: Color { fullColor ? Self.hex(dark ? 0x6B93F5 : 0x4B7BEC) : .primary } // --accent-blue
    var accentSoft: Color { fullColor ? Self.hex(dark ? 0x485A88 : 0xAEC4F6) : Color.primary.opacity(0.45) } // --accent-blue-soft
    var accentText: Color { fullColor ? Self.hex(dark ? 0x6B93F5 : 0x3366D6) : .primary } // --accent-text
    /// --time-fill: 30% accent over the track
    var timeFill: Color {
        fullColor ? Self.rgb(mixRGB(dark ? (107, 147, 245) : (75, 123, 236), dark ? (58, 58, 60) : (234, 234, 234), 0.3))
                  : Color.primary.opacity(0.4)
    }
    /// .limit-chip: the card on a tinted card, the track on a plain one
    func chip(onTint: Bool) -> Color { onTint && fullColor ? cardBg : track }
    /// Active segment: the card; on a tinted desktop see-through, or its text disappears
    var segment: Color { fullColor ? cardBg : Color.primary.opacity(0.25) }
    var icon: Color { fullColor ? Self.hex(dark ? 0x9A9A9E : 0x8A8A8A) : .secondary } // --icon-color
    var stale: Color { Self.hex(0xFF9500) }      // --status-stale
    var stressMid: Color { fullColor ? Self.hex(0xFF9500) : .primary } // --stress-mid

    func stress(_ pct: Int) -> Color { fullColor ? Self.rgb(stressColor(pct)) : .primary }
    /// --stress-track: 30% stress colour over the (tinted) card
    func stressTrack(_ pct: Int, tint: Double) -> Color {
        guard fullColor else { return Color.primary.opacity(0.25) }
        let s = stressColor(pct), card = dark ? widgetCardDark : widgetCardLight
        return Self.rgb(mixRGB(s, mixRGB(s, card, tint), 0.3))
    }
    func readable(_ pct: Int, tint: Double) -> Color {
        fullColor ? Self.rgb(readableStressColor(pct, dark: dark, tint: tint)) : .primary
    }
    /// --stress-tint over the card (small widget)
    func tinted(_ pct: Int?) -> Color {
        guard let pct, fullColor else { return cardBg }
        return Self.rgb(mixRGB(stressColor(pct), dark ? widgetCardDark : widgetCardLight, stressTint(dark: dark)))
    }
}

enum Size {
    static let space1: CGFloat = 1, space2: CGFloat = 2, space4: CGFloat = 4, space5: CGFloat = 5, space6: CGFloat = 6
    static let space8: CGFloat = 8, space10: CGFloat = 10, space12: CGFloat = 12
    static let margin: CGFloat = 16          // --space-16
    static let bar: CGFloat = 6              // --size-bar
    static let tick: CGFloat = 2             // --size-tick
    static let radiusBar: CGFloat = 3        // --radius-bar
    static let radiusChip: CGFloat = 4       // --radius-chip
    static let dot: CGFloat = 6              // --size-dot-small
    static let button: CGFloat = 20
    static let busyOpacity = 0.6             // --opacity-busy
    // Type: --text-*
    static let face: CGFloat = 14, faceXS: CGFloat = 11, valueLg: CGFloat = 20, title: CGFloat = 15
    static let body: CGFloat = 13, secondary: CGFloat = 12, caption: CGFloat = 11, label: CGFloat = 10
    static let trendLabel: CGFloat = 9       // --text-trend-widget: the widest label fits its column unscaled
    // Row grid: ring 28 · name 1fr · % 46 · week 76
    static let rowRing: CGFloat = 28, rowPct: CGFloat = 46, rowWeek: CGFloat = 76
}

// MARK: - Root

struct WidgetRoot: View {
    let entry: UsageEntry
    @Environment(\.widgetFamily) var family
    @Environment(\.colorScheme) var scheme

    var body: some View {
        if #available(macOS 14.0, *) {
            Modern(entry: entry, family: family, dark: scheme == .dark)
        } else {
            let tokens = Tokens(dark: scheme == .dark, fullColor: true)
            Content(entry: entry, family: family, tokens: tokens, interactive: false)
                .padding(Size.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(background(tokens))
                .widgetURL(Shared.url("open"))
        }
    }

    func background(_ t: Tokens) -> Color {
        family == .systemSmall ? t.tinted(Content.smallSource(entry)?.pct) : t.cardBg
    }
}

@available(macOS 14.0, *)
struct Modern: View {
    let entry: UsageEntry
    let family: WidgetFamily
    let dark: Bool
    @Environment(\.widgetRenderingMode) var mode

    var body: some View {
        let tokens = Tokens(dark: dark, fullColor: mode == .fullColor)
        Content(entry: entry, family: family, tokens: tokens, interactive: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .containerBackground(for: .widget) {
                family == .systemSmall ? tokens.tinted(Content.smallSource(entry)?.pct) : tokens.cardBg
            }
            .widgetURL(Shared.url("open"))
    }
}

// MARK: - Content per size

struct Content: View {
    let entry: UsageEntry
    let family: WidgetFamily
    let tokens: Tokens
    let interactive: Bool
    let lang: String
    let fmt: UsageFormatter?
    let views: [WidgetSourceView]

    init(entry: UsageEntry, family: WidgetFamily, tokens: Tokens, interactive: Bool) {
        self.entry = entry; self.family = family; self.tokens = tokens; self.interactive = interactive
        lang = Shared.lang(entry.snapshot)
        let fmt = Shared.strings.map { UsageFormatter(strings: $0, now: entry.date) }
        self.fmt = fmt
        views = entry.snapshot.flatMap { s in fmt?.widgetViews(s) } ?? []
    }

    func t(_ key: String, _ kw: [String: Any] = [:]) -> String { Shared.t(key, lang, kw) }

    static func smallSource(_ entry: UsageEntry) -> WidgetSourceView? {
        guard let s = entry.snapshot, let strings = Shared.strings else { return nil }
        return widgetSmallSource(UsageFormatter(strings: strings, now: entry.date).widgetViews(s), pinned: entry.pinned)
    }

    var body: some View {
        if views.isEmpty {
            empty
        } else {
            switch family {
            case .systemSmall: small
            case .systemLarge: large
            default: medium
            }
        }
    }

    // MARK: Buttons

    /// Refresh: an AppIntent the running app answers (Darwin notification); when the
    /// app is not running (or may have died: every source is stale) a link that starts
    /// it, so the button always does something. Each click is one full turn;
    /// WidgetKit only animates from one picture to the next, it cannot keep spinning.
    @ViewBuilder var refresh: some View {
        let busy = (entry.snapshot?.fetching ?? false)
        let icon = RefreshIcon()
            .stroke(tokens.icon, style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            .frame(width: RefreshIcon.size, height: RefreshIcon.size)
            .modifier(Turn(angle: Double(entry.state.turns) * 360))
            .opacity(busy ? Size.busyOpacity : 1)
            .frame(width: Size.button, height: Size.button)
            .contentShape(Rectangle())
            .accessibilityLabel(t("btn_refresh"))
        let appAlive = entry.snapshot.map { widgetAppAnswers($0, views) } ?? false
        if #available(macOS 14.0, *), interactive, appAlive {
            Button(intent: RefreshIntent()) { icon }.buttonStyle(.plain)
        } else {
            Link(destination: Shared.url("refresh")) { icon }
        }
    }

    @ViewBuilder func updatedLabel(_ text: String?) -> some View {
        if let text {
            HStack(spacing: Size.space6) {
                Circle().fill(tokens.stale).frame(width: Size.dot, height: Size.dot)
                Text(text).font(.system(size: Size.caption)).foregroundColor(tokens.muted).lineLimit(1)
            }
        }
    }

    // MARK: Small (W1, W5, W7)

    @ViewBuilder var small: some View {
        if let v = widgetSmallSource(views, pinned: entry.pinned) {
            VStack(alignment: .leading, spacing: Size.space10) {
                HStack(spacing: Size.space8) {
                    Text(v.name).font(.system(size: Size.secondary, weight: .semibold)).foregroundColor(tokens.text).lineLimit(1)
                    boostChip(v.boost)
                    Spacer(minLength: 0)
                    refresh
                }
                HStack(spacing: Size.space10) {
                    Ring(pct: v.pct, size: 68, stroke: 7, tint: stressTint(dark: tokens.dark), tokens: tokens,
                         now: v.sessionElapsed, usual: v.usualPct) {
                        VStack(spacing: 0) {
                            Text(v.face).font(.system(size: Size.face))
                            Text("\(v.pct ?? 0)%")
                                .font(.system(size: (v.pct ?? 0) >= 100 ? Size.title : Size.valueLg, weight: .semibold).monospacedDigit())
                                .foregroundColor(tokens.readable(v.pct ?? 0, tint: stressTint(dark: tokens.dark)))
                                .rolling(v.pct ?? 0)
                        }
                    }
                    .id(v.id)   // another source fades in; its number is no rise or fall
                    VStack(alignment: .leading, spacing: Size.space1) {
                        Text(t(v.isMonth ? "card_month_plain" : "card_session_plain"))
                        if let at = v.resetAt {
                            bolded(t("widget_reset_at", ["when": "\u{0}"]), at)
                        } else if let r = v.resetText {
                            bolded(t("breakdown_model_reset", ["when": "\u{0}"]), r)
                        }
                    }
                    .font(.system(size: Size.caption)).foregroundColor(tokens.muted).lineLimit(1)
                    .minimumScaleFactor(0.75)   // "over 2u 40m" next to a 100% ring
                    .still()
                }
                Spacer(minLength: 0)
                if let u = v.updated {
                    updatedLabel(u)
                } else if let x = v.extraText {
                    Text("💸 " + x).font(.system(size: Size.caption)).foregroundColor(tokens.text).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !v.isMonth, let w = v.weekPct {
                    VStack(alignment: .leading, spacing: Size.space4) {
                        HStack {
                            weekLabel(w)
                            Spacer(minLength: Size.space6)
                            Text(v.weekReset ?? "").foregroundColor(tokens.muted)
                        }
                        .font(.system(size: Size.caption)).lineLimit(1)
                        WeekBar(pct: w, elapsed: v.weekElapsed, extra: v.extraPct, tokens: tokens)
                    }
                    .id(v.id)
                }
            }
        }
    }

    /// "2x" beside the name: the session's limit is raised (.limit-chip in the popover).
    @ViewBuilder func boostChip(_ text: String?) -> some View {
        if let text {
            Text(text).font(.system(size: Size.label, weight: .semibold)).foregroundColor(tokens.text)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, Size.space5).padding(.vertical, Size.space1)
                .background(RoundedRectangle(cornerRadius: Size.radiusChip).fill(tokens.chip(onTint: family == .systemSmall)))
        }
    }

    /// "resets {when}" with the value on its own line, bold (W1 side column).
    @ViewBuilder func bolded(_ template: String, _ value: String) -> some View {
        let parts = template.components(separatedBy: "\u{0}")
        let before = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
        if !before.isEmpty { Text(before) }
        Text(value).font(.system(size: Size.secondary, weight: .semibold)).foregroundColor(tokens.text)
    }

    func weekLabel(_ pct: Int) -> some View {
        (Text("\(pct)%").fontWeight(.semibold).foregroundColor(tokens.accentText)
            + Text(" " + t("card_week_plain")).foregroundColor(tokens.muted))
            .font(.system(size: Size.caption))
            .rolling(pct)
    }

    // MARK: Medium (W2, W6, W8)

    var medium: some View {
        let (rows, more) = widgetMediumRows(views)
        return VStack(alignment: .leading, spacing: Size.space8) {
            ForEach(rows, id: \.id) { row($0, week: true) }
            Spacer(minLength: 0)
            HStack(spacing: Size.space8) {
                refresh.padding(.horizontal, Size.space4)
                if more > 0 {
                    Text(t("widget_more", ["n": more])).font(.system(size: Size.caption)).foregroundColor(tokens.muted)
                }
                updatedLabel(fmt?.widgetUpdated(views))
                Spacer(minLength: 0)
            }
        }
    }

    func row(_ v: WidgetSourceView, week: Bool) -> some View {
        HStack(spacing: Size.space8) {
            Ring(pct: v.pct, size: Size.rowRing, stroke: 4, tint: 0, tokens: tokens, now: v.sessionElapsed) {
                Text(v.face).font(.system(size: Size.faceXS))
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Size.space6) {
                    Text(v.name).font(.system(size: Size.body, weight: .semibold)).foregroundColor(tokens.text)
                    boostChip(v.boost)
                }
                Text(v.extraText.map { "💸 " + $0 } ?? fmt?.widgetCaption(v, lang: lang) ?? "")
                    .font(.system(size: Size.caption)).foregroundColor(tokens.muted)
                    .still()
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(v.pct.map { "\($0)%" } ?? "—")
                .font(.system(size: Size.title, weight: .semibold).monospacedDigit())
                .foregroundColor(tokens.readable(v.pct ?? 0, tint: 0))
                .rolling(v.pct ?? 0)
                .frame(width: Size.rowPct, alignment: .trailing)
            if week {
                VStack(alignment: .leading, spacing: Size.space4) {
                    if v.isMonth {
                        Text(t("card_month_plain")).font(.system(size: Size.caption)).foregroundColor(tokens.muted)
                    } else if let w = v.weekPct {
                        weekLabel(w).lineLimit(1)
                        WeekBar(pct: w, elapsed: v.weekElapsed, extra: v.extraPct, tokens: tokens)
                    }
                }
                .frame(width: Size.rowWeek, alignment: .leading)
            }
        }
        .frame(minHeight: 30)
    }

    // MARK: Large (W3)

    var large: some View {
        let choices = widgetTrendChoices(views)
        // A click only counts while there is a choice on screen
        let pin = choices.isEmpty ? entry.pinned : entry.state.trendPin(configured: entry.pinned)
        let trendSource = widgetTrendSource(views, pinned: pin)
        let trend = trendSource.flatMap { s in entry.snapshot?.sources.first { $0.id == s.id }?.trend }
        return VStack(alignment: .leading, spacing: Size.space10) {
            VStack(alignment: .leading, spacing: Size.space8) {
                ForEach(views.prefix(5), id: \.id) { row($0, week: false) }
            }
            if let trendSource, let trend {
                Rectangle().fill(tokens.track).frame(height: Size.space1)
                TrendView(source: trendSource, trend: trend, view: entry.state.trendView,
                          choices: choices, configured: entry.pinned ?? "auto",
                          interactive: interactive, tokens: tokens, t: t)
            } else {
                Spacer(minLength: 0)
            }
            // Bottom bar as in medium: refresh under the rings
            HStack(spacing: Size.space8) {
                refresh.padding(.horizontal, Size.space4)
                updatedLabel(fmt?.widgetUpdated(views))
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Empty, not logged in (W7, W8)

    var empty: some View {
        let loggedOut = entry.snapshot?.status == "not_logged_in"
        return VStack(alignment: .leading, spacing: Size.space8) {
            HStack {
                Text(loggedOut ? t("source_claude") : "").font(.system(size: Size.secondary, weight: .semibold))
                    .foregroundColor(tokens.text)
                Spacer(minLength: 0)
                if loggedOut { refresh }
            }
            Spacer(minLength: 0)
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: Size.space8) { emptyRing; emptyText(loggedOut) }
            } else {
                HStack(spacing: Size.space12) { emptyRing; emptyText(loggedOut) }
            }
            Spacer(minLength: 0)
        }
    }
}

extension Content {
    var emptyRing: some View { Ring(pct: nil, size: 56, stroke: 6, tint: 0, tokens: tokens) { EmptyView() } }
    func emptyText(_ loggedOut: Bool) -> some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            Text(loggedOut ? t("status_not_logged_in") : "Usage Meter")
                .font(.system(size: Size.body, weight: .semibold)).foregroundColor(tokens.text)
            Text(loggedOut ? t("reason_not_logged_in") : t("widget_open_app"))
                .font(.system(size: Size.caption)).foregroundColor(tokens.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Pieces

struct Ring<Inner: View>: View {
    let pct: Int?
    let size: CGFloat
    let stroke: CGFloat
    let tint: Double
    let tokens: Tokens
    /// Elapsed share of the session: a mark across the ring (.ring-now)
    var now: Double? = nil
    /// Where the usual limit lies: a gap in the ring (.ring-usual)
    var usual: Double? = nil
    @ViewBuilder let inner: () -> Inner

    var body: some View {
        let p = pct ?? 0
        ZStack {
            Circle().inset(by: stroke / 2)
                .stroke(pct == nil ? tokens.track : tokens.stressTrack(p, tint: tint), lineWidth: stroke)
            // Always there (invisible at 0%), so the fill grows instead of appearing
            Circle().inset(by: stroke / 2)
                .trim(from: 0, to: CGFloat(min(p, 100)) / 100)
                .stroke(tokens.stress(p), style: StrokeStyle(lineWidth: stroke, lineCap: p >= 100 ? .butt : .round))
                .rotationEffect(.degrees(-90))
                .opacity(p > 0 ? 1 : 0)
                .motion(Motion.fill, value: p)
                .accentable()
            if let usual { mark(usual, length: stroke).blendMode(.destinationOut) }
            if let now {
                // Tinted desktop: mark and fill share one colour, so a gap sets it apart
                if !tokens.fullColor { mark(now, length: stroke, width: Size.space6).blendMode(.destinationOut) }
                mark(now, length: stroke + Size.space2).foregroundColor(tokens.text)
            }
            inner()
        }
        .compositingGroup()
        .frame(width: size, height: size)
    }

    /// A line across the ring at `pct` of its circle, clockwise from the top.
    func mark(_ pct: Double, length: CGFloat, width: CGFloat = Size.tick) -> some View {
        Capsule().frame(width: width, height: length)
            .offset(y: -(size - stroke) / 2)
            .rotationEffect(.degrees(pct * 3.6))
    }
}

/// Week bar: elapsed time behind, use in front, a tick where the time stands
/// when use runs ahead, orange over it while extra usage is spent.
struct WeekBar: View {
    let pct: Int
    let elapsed: Double?
    let extra: Double?
    let tokens: Tokens

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: Size.radiusBar).fill(tokens.track)
                if let e = elapsed {
                    RoundedRectangle(cornerRadius: Size.radiusBar).fill(tokens.timeFill).frame(width: w * CGFloat(e) / 100)
                }
                RoundedRectangle(cornerRadius: Size.radiusBar).fill(tokens.accentBlue)
                    .frame(width: w * CGFloat(min(max(pct, 0), 100)) / 100)
                    .motion(Motion.fill, value: pct).accentable()
                if let e = elapsed, Double(pct) >= e {
                    Rectangle().fill(tokens.text).frame(width: Size.tick).offset(x: w * CGFloat(e) / 100 - Size.tick / 2)
                }
                if let x = extra {
                    RoundedRectangle(cornerRadius: Size.radiusBar).fill(tokens.stressMid)
                        .frame(width: w * CGFloat(min(max(x, 0), 100)) / 100).accentable()
                }
            }
        }
        .frame(height: Size.bar)
        .clipShape(RoundedRectangle(cornerRadius: Size.radiusBar))
    }
}

struct TrendView: View {
    let source: WidgetSourceView
    let trend: WidgetTrend
    let view: String
    /// The two sources to choose from; empty = the name as plain text
    let choices: [WidgetSourceView]
    let configured: String
    let interactive: Bool
    let tokens: Tokens
    let t: (String, [String: Any]) -> String

    var body: some View {
        let cols = view == "daily" ? trend.days : trend.weeks
        VStack(alignment: .leading, spacing: Size.space6) {
            HStack(spacing: Size.space8) {
                sources
                Spacer(minLength: 0)
                weeklyDaily
            }
            .lineLimit(1)
            HStack(alignment: .bottom, spacing: Size.space6) {
                ForEach(Array(cols.enumerated()), id: \.offset) { _, c in column(c) }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .id(source.id + view)   // another chart fades in; bars only grow within one
        }
    }

    /// Looks like a control only where there is something to choose.
    @ViewBuilder var sources: some View {
        if choices.isEmpty {
            Text(source.name).font(.system(size: Size.caption, weight: .semibold)).foregroundColor(tokens.text)
        } else {
            segmented {
                ForEach(choices, id: \.id) { s in
                    let label = segment(s.name, active: s.id == source.id)
                    if #available(macOS 14.0, *), interactive {
                        Button(intent: TrendSourceIntent(source: s.id, configured: configured)) { label }.buttonStyle(.plain)
                    } else { label }
                }
            }
        }
    }

    var weeklyDaily: some View {
        segmented {
            ForEach(["weekly", "daily"], id: \.self) { v in
                let label = segment(t("trends_" + v, [:]), active: v == view)
                if #available(macOS 14.0, *), interactive {
                    Button(intent: TrendViewIntent(view: v)) { label }.buttonStyle(.plain)
                } else { label }
            }
        }
    }

    func segmented<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 0, content: content)
            .padding(Size.space2)
            .background(RoundedRectangle(cornerRadius: 7).fill(tokens.track))
    }

    func segment(_ text: String, active: Bool) -> some View {
        Text(text)
            .font(.system(size: Size.caption, weight: active ? .semibold : .regular))
            .foregroundColor(tokens.text)
            .padding(.horizontal, Size.space8).padding(.vertical, Size.space2)
            .background(RoundedRectangle(cornerRadius: 5).fill(active ? tokens.segment : Color.clear))
            .contentShape(Rectangle())
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    func column(_ c: WidgetTrendColumn) -> some View {
        // Days run 0–50% of the weekly limit: doubled, as in the popover
        let height = c.pct.map { Double(min(100, view == "daily" ? $0 * 2 : $0)) / 100 } ?? 0
        let value: String = {
            guard let p = c.pct else { return "–" }
            if view == "daily" { return p > 0 ? "+\(p)%" : "0" }
            return c.full ? t("trends_full", [:]) : "\(p)%"
        }()
        return VStack(spacing: Size.space2) {
            GeometryReader { g in
                VStack {
                    Spacer(minLength: 0)
                    if c.pct == nil {
                        // A gap: dotted, never a 0% bar
                        Rectangle().stroke(style: StrokeStyle(lineWidth: Size.space2, dash: [Size.space2, Size.space2]))
                            .foregroundColor(tokens.track).frame(height: Size.space1)
                    } else {
                        RoundedRectangle(cornerRadius: Size.radiusBar)
                            .fill(c.current ? tokens.accentSoft : tokens.accentBlue)
                            .frame(height: max(Size.space2, g.size.height * height))
                            .motion(Motion.fill, value: c.pct ?? 0)
                            .accentable()
                    }
                }
            }
            Text(value).font(.system(size: Size.trendLabel, weight: c.pct == nil ? .regular : .semibold).monospacedDigit())
                .foregroundColor(c.pct == nil ? tokens.muted : tokens.text)
            Text(c.label).font(.system(size: Size.trendLabel)).foregroundColor(tokens.muted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Motion (macOS 14+; older widgets change without it)

enum Motion {
    static let fill = Animation.timingCurve(0.16, 1, 0.3, 1, duration: 0.6)   // --ease-out, --dur-fill
    static let spin = Animation.easeInOut(duration: 1)                        // --dur-spin
}

struct MotionModifier<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) var reduce
    func body(content: Self.Content) -> some View { content.animation(reduce ? nil : animation, value: value) }
}

/// The popover's refresh icon (dashboard.html, 15 x 15). Drawn here because the circle of the
/// system symbol is not in the middle of its box, and macOS fades a turned symbol instead of
/// turning it; a shape turns smoothly.
struct RefreshIcon: Shape {
    static let size: CGFloat = 13
    func path(in rect: CGRect) -> Path {
        let k = rect.width / 15
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var p = Path()
        p.addArc(center: pt(7.5, 7.5), radius: 6 * k, startAngle: .zero, endAngle: .degrees(318.7), clockwise: false)
        p.move(to: pt(13.5, 2.5)); p.addLine(to: pt(13.5, 5.5)); p.addLine(to: pt(10.5, 5.5))
        return p
    }
}

/// The refresh icon's turn; stands still with reduced motion.
struct Turn: ViewModifier {
    let angle: Double
    @Environment(\.accessibilityReduceMotion) var reduce
    func body(content: Self.Content) -> some View {
        content.rotationEffect(.degrees(reduce ? 0 : angle)).animation(reduce ? nil : Motion.spin, value: angle)
    }
}

extension View {
    func motion<V: Equatable>(_ a: Animation, value: V) -> some View { modifier(MotionModifier(animation: a, value: value)) }

    /// Digits roll up or down to a new percentage.
    @ViewBuilder func rolling(_ value: Int) -> some View {
        if #available(macOS 14.0, *) {
            contentTransition(.numericText(value: Double(value))).motion(Motion.fill, value: value)
        } else { self }
    }

    /// Countdowns change without the default blur: no movement without news.
    @ViewBuilder func still() -> some View {
        if #available(macOS 14.0, *) { contentTransition(.identity) } else { self }
    }

    /// The fill keeps the accent on a tinted desktop (macOS 14+).
    @ViewBuilder func accentable() -> some View {
        if #available(macOS 14.0, *) { self.widgetAccentable() } else { self }
    }
}
