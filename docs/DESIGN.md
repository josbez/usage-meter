# Usage Meter — design system

How the popover looks and why. The popover is one page, [`dev/dashboard.html`](../dev/dashboard.html), shown in a WKWebView at a fixed width of 360 px.

**The design system leads.** It is published as a Claude Design artifact (private): <https://claude.ai/artifact/YXYFx4aQeGdwM7nHP78vCa>. Its tokens are implemented in the `:root` block at the top of `dashboard.html`; this document explains them. The artifact, `:root` and this document must always say the same thing (see [Design system first](#design-system-first)).
## Principles

- **One job.** Show at a glance how much room is left. Anything that does not serve that stays out.
- **Native macOS.** System font, system-like greys, Apple status colours. The only brand element is the app icon.
- **Data first.** Show only what the source demonstrably returns. Unknown means show nothing; never invent values, marks or copy. 0% only when the source reports 0 (a window that just reset); no numbers (never fetched, not logged in) is "—", never 0, in the menu bar too.
- **Colour means load.** The only expressive colour is the session stress ramp. Blue is the week. Everything else is neutral.
- **Quiet.** Few borders, no shadows on cards, no coloured side bars. Hierarchy comes from size, weight and `--muted`.
- **Light and dark are equal.** Every colour token has both values.

## Design system first

Every UI change starts from the design system and leaves it up to date.

1. **Look it up first.** Read the artifact's README, tokens and the guide of the component you touch before you change the UI. Build with what is there.
2. **Missing or wrong? Change the design system.** A new token, a changed value, a new or changed component, a new rule: add it to the artifact in the same piece of work, then implement it in `:root` and the CSS, then document it here. Never let the code get ahead of the design system.
3. **Every UI PR updates the design system.** A PR that touches `dev/dashboard.html`, `MenubarIcon.swift`, the app icon, or user-facing copy rules also republishes the artifact (tokens, README, component guides and previews it affects) and says so in its description. A pure refactor with no visible change still syncs renamed or removed tokens.
4. **Names are identical.** A token is `name` in the artifact and `--name` in `:root`. Values the artifact cannot hold as a token (`color-mix()`, motion) are given as computed values or described in its README.
5. **One artifact.** There is one design system for Usage Meter. Don't create a second one; revise this one.

## Rules for changing the UI

1. **Use tokens only.** No colour, size, space, radius, font size, weight or duration as a literal in a rule. Need a new value? Add it to the design system, then as a token to `:root` (and its dark value if it is a colour), then document it here.
2. **Contrast WCAG 2.2 AA.** Text ≥ 4.5:1 on every background it can sit on: card, page, and the tinted session card, in light and dark. Work it out before adding a colour. Fills (`--accent-blue`, `--time-fill`, the stress colours) are never text colours.
3. **All user text through `swift/Resources/strings.json`**, Dutch and English, every key in both.
4. **Prove "no visible change".** A refactor must leave every computed style and box identical; compare before and after in the browser with fake data (see Verifying).
5. Fixed width 360. Both views report their content height through the `resize` message (`{height, main}`); the main view grows with the number of model cards and the popover opens at its last height (`mainHeight`, clamped 160–860 in `AppDelegate.swift`). Never change the menu bar title or icon while the popover is open.

## Tokens

All names below are CSS custom properties in `dev/dashboard.html`.

### Colour

| Token | Light | Dark | Use |
|---|---|---|---|
| `--bg` | `#F0F0F0` | `#1C1C1E` | Page behind the cards |
| `--card-bg` | `#FFFFFF` | `#2C2C2E` | Cards, settings cards, menu bar pill |
| `--text` | `#1A1A1A` | `#F2F2F2` | Primary text |
| `--muted` | `#636366` | `#ABABB0` | Secondary text; ≥ 4.5:1 on card, page and tinted session card |
| `--track` | `#EAEAEA` | `#3A3A3C` | The universal "empty": bar track, segmented track, row divider, switch off |
| `--on-accent` | `#FFFFFF` | same | Text on `--accent-fill-strong`, switch knob |
| `--accent-blue` | `#4B7BEC` | `#6B93F5` | Week bar fill (fills only) |
| `--accent-blue-soft` | `#AEC4F6` | `#485A88` | Trends: the running week or day (45% `accent-blue` on the card, precomputed: no `color-mix` on macOS 11; fill only) |
| `--time-fill` | `accent-blue` 30% over `track` | same formula | Elapsed week behind the usage fill |
| `--accent-text` | `#3366D6` (5.23:1) | `= accent-blue` (4.72:1) | Week % as text, focus ring |
| `--accent-fill-strong` | `#3366D6` | same | Update button fill: `--on-accent` on it 5.23:1 in both themes (taak 60) |
| `--icon-color` | `#8A8A8A` | `#9A9A9E` | Header icon buttons (icons: 3:1 is enough) |
| `--icon-hover-bg` | `rgba(0,0,0,.07)` | `rgba(255,255,255,.08)` | Icon button hover |
| `--icon-hover-color` | `#1A1A1A` | `#F2F2F2` | Icon colour on hover |
| `--status-ok` | `#34C759` | same | Connected, switch on |
| `--status-stale` | `#FF9500` | same | Stale data, update badge |
| `--status-error` | `#FF3B30` | same | Not logged in, outage (dots and badges only) |
| `--status-error-text` | `#D70015` (5.39:1) | `#FF6961` (4.95:1) | Update error as text (taak 60) |
| `--stress-low` | `#34C759` | same | Session colour at 0% (system green; was `#2FA84A` until taak 87) |
| `--stress-mid` | `#FF9500` | same | Session colour at 50% |
| `--stress-high` | `#FF3B30` | same | Session colour at 100% |
| `--stress-tint` | `14%` | `10%` | Session card = stress colour at this share over `--card-bg`. Less in dark: at 14% `--muted` drops to 4.15:1 on yellow-green. The widget uses the same (`stressTint(dark:)`) |
| `--stress-track` | `30%` | same | Donut track = stress colour at this share over `--card-bg` |

**The stress ramp.** `colorForPct()` reads the three `--stress-*` tokens and blends in HSL (hue the short way round, saturation and lightness linear): 0–50% from low to mid, 50–100% from mid to high. Not in RGB: a straight RGB blend from green to orange goes grey-olive half-way (taak 87). The algorithm lives once in Swift (`StressColor.swift`: widget, notifications, menu bar ring) and once in `dashboard.html` between the `stress-ramp:begin/end` markers; `StressRampParityTests` runs that JS and compares every 0.25%, and checks the Swift stops against the CSS tokens. The result is set as `--stress-color` on the session card. As text it is never used directly: `readableStressColor()` mixes in black (light) or white (dark) in 5% steps until it reaches 4.6:1 on the tinted card. 

### Type

One family, `--font-system` (`-apple-system, BlinkMacSystemFont, 'SF Pro Text', sans-serif`), plus `--font-mono` for the version chip.

| Token | Size | Typical weight | Use |
|---|---|---|---|
| `--text-face-card` | 25px | — | Emoji in a model card's ring |
| `--text-value-lg` | 20px | bold | Session % on a model card |
| `--text-name` | 14px | bold | Source name on its card |
| `--text-title` | 15px | bold | Header title |
| `--text-body` | 13px | regular / semibold / bold | Body, row titles, session %, week % |
| `--text-secondary` | 12px | regular / semibold | Session reset, row values, footer status, buttons |
| `--text-caption` | 11px | regular / semibold | Footer, week reset, sub lines, segmented, resets link |
| `--text-group` | 10.5px | semibold, caps | Group label above a settings card |
| `--text-label` | 10px | semibold, caps | Label inside a card ("CURRENT SESSION") |

Weights: `--weight-regular` 400, `--weight-medium` 500 (menu bar pill), `--weight-semibold` 600, `--weight-bold` 700. Uppercase labels use `--tracking-caps` (0.06em). Digits that line up get `tabular-nums`.

### Space

Named by their pixel value, because the popover has one fixed width and every value is a deliberate pixel decision: `--space-1` 1, `--space-2` 2, `--space-4` 4, `--space-5` 5, `--space-6` 6, `--space-8` 8, `--space-9` 9, `--space-10` 10, `--space-12` 12, `--space-14` 14.

The ones that carry the layout:

- `--space-14`: popover edge (top and sides) and card padding. **Settings cards are 14 px all round too**: `.card` comes after `.settings-card` in the cascade and wins over its `4px 14px`. Rows bring their own 8 px on top of that. Do not make settings tighter (decided 7-10-2026). Exception (taak 65): the small cards below the main groups (version, "Show on overview", hidden sources) and the Connection card on a model screen are `.compact`: `--space-6` top and bottom, rows at `--size-row-compact`, so a one-row card is 52 px, not 68–74.
- `--space-12`: popover bottom edge.
- `--space-10`: between cards and sections, inside a settings row.
- `--space-8`: between header buttons, settings row padding, week header to bar.
- `--space-4`: label to value inside a card.
- `--space-5`: group label to its card; week bar to its footer.

### Radius

`--radius-bar` 3 (bars, focus ring) · `--radius-chip` 4 (version chip) · `--radius-sm` 5 (active segment, pill) · `--radius-md` 6 (icon and update buttons) · `--radius-control` 7 (segmented) · `--radius-inset` 8 (preview strip) · `--radius-pill` 11 (switch) · `--radius-card` 12 (cards) · `--radius-round` 50% (dots, knob).

### Size

`--size-popover-width` 360 · `--size-icon-button` 28 · `--size-donut-card` 64 (stroke 7, r 26, in the SVG) · `--size-segmented` 186 (every segmented control, equal segments) · `--size-bar` 6 · `--size-bar-thin` 3 (breakdown bars under the week, taak 36; trends' orange cap) · `--size-tr-col` 26 · `--size-tr-chart` 72 (trends column width and height at 100%, taak 40) · `--size-segmented-sm` 128 (the Weekly | Daily switch beside a group label) · `--size-tick` 2 · `--size-dot` 7 · `--size-dot-small` 6 · `--size-row` 46 · `--size-row-compact` 40 · `--size-pill` 22 · `--size-switch-w` 36 × `--size-switch-h` 21 with `--size-knob` 17 (knob travel is computed from these) · `--max-pill` 220 · `--size-focus-ring` 2 · `--underline-strong` 2.

### Shadow, opacity, motion

- `--shadow-segment` `0 1px 2px rgba(0,0,0,.15)`, `--shadow-knob` `0 1px 2px rgba(0,0,0,.25)`. Cards have no shadow.
- `--opacity-disabled` 0.4 (switch), `--opacity-busy` 0.6 (update button while working).
- `--ease-out` `cubic-bezier(0.16, 1, 0.3, 1)`; `--dur-fast` 0.15s (hover, segment), `--dur-base` 0.2s (switch), `--dur-slow` 0.4s (stress colour), `--dur-fill` 0.6s (donut and bar fill on open), `--dur-spin` 1s, `--dur-pulse` 1.5s, `--dur-shake` 3s (skull at 100%).
- The view switch (main ↔ settings) is animated in JavaScript: a 300 ms cross-fade, ease-in-out, 8 px slide: the new view lies over the old one (never an empty popover), the old one is gone at 60 %, the new one starts at 35 %; the title swaps halfway. The new view is measured first and the popover resizes from the first frame, so resize and fade are one movement. Respect `prefers-reduced-motion`.

### Deliberate literals

These stay numbers in the CSS on purpose: optical baseline nudges (`vertical-align: -2px` on the ring preview, `1px` on the version chip), the skull-shake keyframes, the pulse keyframe, SVG geometry in the markup (donut, menu bar ring, icons), and the 360/296 constants in Swift.

## Components

**Naming:** the cards on the overview are *model cards* (one per model provider: Claude, ChatGPT, …), not "the Claude card"; the app also serves people without Claude. In code they are still `.source-card` / `source`.

All in `dev/dashboard.html`; the design-system artifact has a live preview and notes for each.

- **Header**: title (`--text-title`) and 28 px icon buttons (settings, refresh, close: the gear sits left of refresh, so refresh and close don't move when the gear makes way for the back chevron; back chevron off the overview). The gear carries a 6 px badge only for an update (taak 65).
- **Model card** (one per source, stacked; taak 55f): tinted with that source's stress colour (`--stress-tint` over `--card-bg`). Top: 64 px ring with the emoji face (`faceIcon`, seasonal themes in Swift), name, then resets (Claude: a link to claude.ai; others: text) or the plan; session % large with "session · resets in 2h 40m"; "Updated 11:10" when the numbers are old. Below: the week as a `--card-bg` strip (radius 8): "61% week · resets Thu 09:00" and one track with elapsed time behind usage (no "% elapsed" number: it read as a second weekly percentage) and a 2 px tick when usage covers it. A window the source didn't report shows "—" or no strip, never 0. No numbers at all and a problem (not logged in, never fetched; taak 60): neutral card (`--muted` ring and tint, no fill, no face), the capitalised reason in place of the reset line; the footer shows a short status only with several cards (one card says it already), and Claude's resets are underlined only because they are a link. Data: `sourceCard()` in `UsageCore/SourceCards.swift`.
- **Raised limits and "now"** (Claude): when claude.ai marks a limit as raised, a `.limit-chip` ("2x", or "Up to 2x" when only part of the window is raised) stands beside that percentage, `--text` on `--card-bg` (on the week strip `--track`), with the end date as tooltip. A gap in the ring (`.ring-usual`) shows where the usual limit lies, only when the whole session is raised. A `--size-tick` mark across the ring (`.ring-now`) shows how far the five hours are, with "Now: 29 min of 5 hr" in the "Updated" line's place (old numbers win it); under the week bar, on the right, "Now: day 7 of 7". The notch shows the same; its rows only the "2x" text. Not in the menu bar title or the closed notch: a bare "2x" is not clear there.
- **Week strip that expands** (taak 36): only when the source splits its week (Claude: per-model weekly limits when the plan has them, and the split of this week's use per product; ChatGPT: extra model limits). A chevron right of the week line; clicking anywhere on the strip toggles it, never opens the source screen. Inside: "Models" (name, blue %, reset, thin blue bar: a limit of its own) and "Share of this week's use" (name, %, thin grey bar in `--icon-color`, largest first, 0% left out; hover = native tooltip "≈ n% of your weekly limit"). A share is never drawn as part of the week bar. Height + fade over `--dur-base`, none with reduced motion; open state remembered per source. Cursor: no breakdown.
- **Extra usage and credits** (taak 37): in the same strip. Claude's extra usage (only when switched on): one line "Extra usage this month · **€12.60** of €40.00" + thin bar; ChatGPT's paid credits: "Credits · **120** left", no bar (no maximum). **Orange (`--stress-mid`) = extra usage, everywhere**; never red. Monthly cap reached: "Monthly cap reached" in `--muted` in place of the amount. A plan limit at 100% while extra usage or credits are on: a line "💸 Extra usage now active · …" in the strip (also collapsed) and, for extra usage with a cap, an orange fill over the full week bar. The chevron appears as soon as there is anything to show. Severity is logged, not drawn.
- **Your usage** (taak 40): on each source screen, between Connection and the switch, from the app's own history. A Weekly | Daily switch (remembered) beside the group label. **Weekly:** one column per week, the newest on the right (opens there, older weeks scroll in from the left behind a fade); bar = the week's highest % (only a reset lowers it), the running week in `--accent-blue-soft`; under each bar the %, the extra usage spent that week (whole units, "<€1"), "full" when the weekly limit was reached; a bracket per week with the closing reset's date on its right end and the month at a month change. **Daily:** one column per day (last 35 days): "+21%" = share of the weekly limit used that day (bars on a 0–50% scale), "2×" = 5-hour sessions that filled up, € spent; brackets bundle the days of a week, labelled "Week to Dec 11 · 100%" / "This week · 70% so far". **Gaps:** a week or day without a measurement shows "–" over a dotted base line, never 0; the running week shows also at 0%, a finished week seen only at 0% too when its reset stood still (a reset that keeps moving is a week that never started: no column); a day only counts use from a week whose start was seen. An orange cap (`--stress-mid`, `--size-bar-thin`) on a bar = extra usage. Legend only for marks on screen. Below the chart, Weekly only and only with two weeks of breakdown: "This week's use vs last week", one thin grey bar per product with a `--text` tick at last week's share. Nothing measured: the group is hidden.
- **Model card with a month** (taak 41; Cursor): a source with only a billing cycle shows that month in the ring and the large %, with "month · resets Sun Nov 8" (the date, not a time) instead of the session line; no week strip. The menu bar uses the same month, with "—" for the reset time. No notifications or history for a month.
- **Model card without limits** (taak 66; Claude Code on an API key): the neutral tint of the no-data card, no ring, no %: name with chevron, "API" on the right, `card_no_limits` below. Always below every card with numbers. Never in the menu bar.
- **Empty card** (taak 66; no source found at all): no tint (`--card-bg`), the ring as `--track` (the universal empty), no face, no chevron, not clickable. Name `source_none`, below it `source_none_note`, or `source_searching` during the first fetch. Names no tool: the app is model agnostic. Reasons on no-data cards wrap instead of being cut off.
- **Footer** (taak 61): status dot + short status only when something is wrong ("Claude: …" with more than one source); "Updated 2 min ago" only with one source and no problem; hidden when empty. The account (name · org · plan, e-mail in the tooltip) is on Claude's model screen. Only ChatGPT: no Claude status; "Updated …" is ChatGPT's, and only while its card doesn't say "Updated" itself.
- **Age of numbers** (taak 61): one notation everywhere, `ageText()` in `SourceCards.swift`: "just now", "1 min ago", "12 min ago" within the hour, then the time ("14:52") or date. Stand-alone lines start with a capital ("Updated 12:00").
- **Segmented controls** are radio groups named by their row title: one Tab stop (the chosen option), arrow keys move the choice.
- **At 0 %** neither the ring (round cap) nor the week bar draws a dot.
- **Model card opens its screen** (taak 65): the name with a chevron right after it (11 px, `--icon-color`) is a real button labelled "Details for {name}" (the Tab stop and the VoiceOver target); the card's numbers stay readable. A click anywhere on the card also opens it, as a mouse convenience (no role on the card). Resets/plan stay on the right of the header; Claude's resets link keeps its own click (`stopPropagation`). Status badge (taak 65): Claude's own problem (stale, not logged in) or a Claude outage puts the 6 px badge on the top right of the Claude model card's chevron, because the detail is on its screen.
- **Model screen** (taak 65, one per source, same cross-fade as settings, from the right): header = source name, back, refresh, close (no gear). Group "Connection": one row; title = what the source delivers (Claude: name · org · plan, e-mail in the tooltip, no title line without an account label; ChatGPT: "ChatGPT · Plus" only when the plan is known, otherwise no title line), then a dot line with the connection status, and for Claude the service status as a link to status.claude.com. Below, only with two or more sources, a card without label: "Show on overview" with a switch (the name is in the header); the last visible source can't be turned off; turning one off returns to the overview. Back goes to where you came from (overview, or Settings via Sources). About 232 px high.
- **Settings** (taak 65): app-wide only: Menu bar & display, Notifications & refresh, then a card without label with the version/update row, the "Automatic updates" switch (taak 107) and the feedback row (taak 56: an "open in new" icon button on the right, Feather `external-link` like the gear, 28 px `.icon-btn`; opens the feedback form in the browser; a click on the row does the same, as a mouse convenience), then Uninstall / Quit. While at least one source is hidden a "Sources" group sits between Notifications and Version: a row per hidden source (name, grey dot + "Hidden", chevron) that opens its model screen, where it is switched on again. Nothing hidden = no group. About 511 px high, 596 with the group. Row = title (`--text-body` semibold), optional sub line (`--text-caption`, `--muted`, ellipsis), control on the right. Controls: segmented control, switch, update button. Quiet text buttons below (uninstall, quit).
- **Menu bar preview**: pill with the ring and the title text exactly as the menu bar shows it. No numbers from any source: "—" in every style, no face, an empty ring (`noDataTitle` in `Formatting.swift`).

## App icon

`icon/ClaudeUsage.svg` is the source (512 × 512, a 412 × 412 macOS tile with radius 92.5); `icon/ClaudeUsage-1024.png` and `icon/ClaudeUsage.icns` are made from it. A smiling face in a ring with a green arc: the same ring-with-face as the donut. Its colours, taken from the SVG: arc `#76B528` → `#5B931C`, empty ring `#D3E0C0`, plate `#F5F8F0` → `#EBF0E1`, face `#FFD642` → `#FFBA1A` → `#FFA80A`, features `#704400`. Do not redraw it. After changing it, macOS shows the old icon until the icon cache is cleared (see CLAUDE.md).

## Multiple sources (designed in 55e, built in 55f/59)

The early mock-ups are retired; this is built. Every screen and state, on the design system: <https://claude.ai/artifact/PvWKEk3s6bBekSh4cEKwK9> (private Claude Design canvas).

- **Popover (C1b):** no picker. One card per source, stacked. The card is tinted with that source's stress colour (`--stress-tint` over `--card-bg`); top: ring with face, name, plan or resets, session % large; below: the week as a `--card-bg` strip inside the tinted card (radius 8). One source = the same card once. The main view grows with the number of sources.
- **Source names:** "Claude" and "ChatGPT" (not "Codex": the limit covers the whole ChatGPT plan).
- **Menu bar:** the source closest to a limit, with its name when it is not Claude.
- **Only ChatGPT:** when Claude never had numbers (nothing fetched) and another source has, Claude is not there: no card, no Claude model screen, no footer status, no badge for a Claude outage (`claudeAbsent()` in `SourceCards.swift`, `claude_absent` in the data). Once Claude had numbers it stays and reports its problems ("Claude: Not logged in"). With no numbers anywhere: the empty card (taak 66), not Claude's.
- **Automatic updates** (taak 107): a new version installs itself without a dialog, a day after it came out and only while nothing of the app is on screen. Afterwards one silent notification ("Updated to Usage Meter 4.0"); a click opens the release notes. When it fails there is no dialog either: the Update button and its notification are back. New users have it on; who used the app before is asked once.
- **Notifications:** source name first ("ChatGPT: 5-hour limit at 80%"), same thresholds per source, one switch.
- **Settings:** current layout with equal-width segmented controls and the menu bar preview as a line inside the Menu bar row; sources moved to their own screens (taak 65, see Components). Notifications per source follow in 55g.

## Widget (designed in 83, approved 17-12-2026)

Every size and state is on the canvas, page "Widget · taak 83" (boards W1–W13). The widget is SwiftUI, not the popover's HTML, but it uses the same tokens, faces and stress colours (`colorForPct`, `readableStressColor`); contrast ≥ 4.5:1 on the tinted card, light and dark.

**Tokens (widget only):** `--size-widget-s` 170 (small, square) · `--size-widget-m` 364 (medium and large width) · `--size-widget-l` 376 (large height) · `--space-16` 16 (content margin, the system default) · `--radius-widget` 22 (drawn by macOS; in mock-ups only) · `--text-trend-widget` 9 (value and date under a trend column; at 10 the wide ones shrink and the row jumps). Rings: small 68 (stroke 7), rows 28 (stroke 4), messages 56 (stroke 6). Row grid: ring 28 · name 1fr · % 46 · week 76 (large: no week column).

- **Small:** one source, by default "Automatic: closest to a limit" (the menu bar's choice), or pinned in the standard "Edit Widget" sheet (AppIntent configuration, no screen of our own). Card tinted like the model card. Ring = session with face and %, reset on the right, week line with elapsed-time track and tick below. Refresh top right.
- **Medium:** one row per visible source in popover order: ring with face, name + session reset, session % in the readable stress colour, week % with week bar. Room for three; with more, the three closest to a limit and "+N more" (`widget_more`) in the bottom bar, aligned with the names. Refresh bottom left, under the rings.
- **Large:** all visible sources, session only, then the trend from the app's own history (taak 40 columns, "full", gaps). Trend header: source (default the source closest to a limit that has history), Weekly | Daily. The week % is the last column (also at 0%). Refresh bottom left, as in medium.
- **Built (83):** the trend shows the last 9 weeks or 10 days (more do not fit their values). Its source: exactly two sources with history stand next to each other in the trend header, one click each (W3); with one, or three or more (no room), the name is plain text (W12). No dropdown: a widget cannot open a menu. "Edit Widget" sets the starting source (one setting: small = shown source, large = trend source, medium ignores it); changing it there overrides the click. Gaps are a dotted line.
- **Raised limits and "now"** (Claude): the session's "2x" / "Up to 2x" as a chip beside the name in every size (`--text-label`; on the tinted small card `--card-bg`, in rows `--track`), and the `--size-tick` mark for "now" across the ring. The gap for the usual limit only in the small widget's big ring. The week's mark is left out (no room). On a tinted desktop a gap around the mark keeps it visible on the fill. Without the app the mark ends at the reset or at the end of the raise (`WidgetBoost.until`).
- **"Updated"** only when the data is stale (orange dot + time of the last measurement; with the source's name in front while others are fresh); the numbers stay.
- **Without the app running** the widget only derives what the snapshot allows: countdowns run on, after the reset time 0% ("reset at 14:52", `widget_reset_at`, a timeline entry, no fetch), then stale. It never fetches itself (sandboxed extension).
- **States:** not logged in and never fetched use the neutral card (`--track` ring, no face; `widget_open_app`); extra usage active = the "💸 Extra usage now active" line and the orange fill, as on the model card.
- **Tinted desktop** (macOS 14+, accented and vibrant): colour falls away; ring, bars and trend stay legible through opacity (`widgetAccentable` on the fill, track 25%). Faces keep their colour.
- **Interaction:** a click opens the popover (`widgetURL`); refresh is an AppIntent that fetches, or starts the app first (`openAppWhenRun`); each click is one full turn of the icon (`--dur-spin`, ease-in-out), then the new numbers; dimmed while busy (`--opacity-busy`).
- **Motion** (macOS 14+): only when something changed. New percentage: digits roll; ring, week bar and trend bars change with `--dur-fill`, `--ease-out`. On the desktop macOS fades shapes from old to new instead of moving them (seen 19-12-2026). The refresh icon does turn: it is drawn as a shape (the popover's icon), not a system symbol. Another source or Weekly | Daily: fade. Countdowns change without movement. None with reduced motion. WidgetKit only animates from one timeline entry to the next, 2 s at most: no endless spinner, no pulse, no skull shake.
- **No menu bar icon** (83b): hiding the icon is only possible while at least one widget is placed (`set_show_menubar_need_widget`); the app checks at every start and fetch, and puts the icon back with a notification when the last widget goes (`notif_menubar_back_*`). Opening the app again shows the popover as a window with "Show again" on top (`menubar_hidden`, `menubar_show_again`).

## Notch (taak 88)

An alternative to the menu bar item on a Mac with a notch (macOS 12 or later): Settings, "Show in", Menu bar or Notch, never both. The menu bar stays the full fallback: without a notch screen (lid closed, external screen only) the item comes back by itself. Default: Menu bar.

**Always black** (`--notch-bg`), in light and dark: the camera housing disappears in it. Text `--notch-text`, secondary `--notch-muted`, empty bars `--notch-track`. Colours come from the stress ramp, never a literal; cards use `--notch-tint` (14%, hover `--notch-tint-hover` 24%) and rings `--stress-track` over black. Every text colour is at least 4.5:1 on black and on both tints (`NotchTests`, `StressRampParityTests`).

The closed notch is drawn in Swift (`NotchToken` in `UsageCore/Notch.swift`), the open one is `dashboard.html#notch`. `StressRampParityTests` compares both sets of tokens.

| Tokens | Values | Use |
|---|---|---|
| `--notch-radius-closed` / `-open` | 12 / 22 | Bottom corners, and the same radius bent outwards at the top |
| `--notch-pad-outer` / `-inner`, `--notch-gap` | 11 / 7, 6 | Wing: screen side, notch side, ring to number |
| `--notch-ring`, `--notch-ring-stroke` | 16, 2 | Closed ring |
| `--notch-text-closed` / `-moment` | 13 / 11 | Closed text; the line below after a reset |
| `--notch-drop` | 24 | Height of that line |
| `--notch-width` | 480 | Open; closed is as narrow as its text |
| `--notch-surface`, `--notch-segment` | #1C1C1E, #48484A | Settings and detail cards, chosen segment |
| `--notch-pad-open`, `--notch-radius-card` / `-row` | 18, 14 / 10 | Open panel, card, row |
| `--notch-ring-open`, `--notch-text-value` / `-row` | 52, 44 / 18 | The big ring and number; % in a row |
| `--notch-col-name` / `-pct`, `--notch-tr-col` | 132 / 54, 32 | Row columns; a week in the trends |
| `--notch-delay-open` / `-close` | 0.4s / 0.3s | Pointer on it, pointer gone |
| `--notch-dur-open` / `-moment` / `-reset` | 0.25s / 2.5s / 3s | Opening (reference); how long a moment stays |
| `--notch-spring-open-` / `-close-` / `-width-response`, `-damping` | 0.4s / 0.74, 0.3s / 1, 0.3s / 0.8 | Growing bounces a little; shrinking never (it would dip into the menu bar); the width leads |
| `--notch-overshoot-max`, `--notch-radius-span` | 10, 120 | Soft cap past the target; the radius is the open one from this far down, so a taller page never makes the corners jump |
| `--notch-flare-extra` / `-gain` / `-ease` | 8, 0.005, 0.06s | Top corners bend up to this much further than the radius with vertical speed, eased in; at rest top and bottom are equal |
| `--notch-content-fade` | 0.12s | Fastest full fade of the page, also when a move turns around |
| `--notch-content-lift` | 6 | The page sinks in from this far up |

- **Shape:** one black shape that flows into the screen's top edge: its top corners bend outwards with the same radius as its round bottom corners (`notchShape` in `UsageCore/Notch.swift`). At rest the window is exactly that shape.
- **Motion (taak 89, advice of three motion designers):** growing on a light spring, a little past its target and back; shrinking without any bounce. The width leads, the radius follows the height, the top corners flare while it moves fast. The page fades in late and sinks 6 pt into place, so it lands with the shape; closing, it is gone before half. The closed strip fades only between open and closed (never for a moment) and appears once the shape is nearly closed. A new move starts from wherever the shape is, with its speed. Never sideways.
- **Centred on the camera while there is room:** closed, the wider side decides and the other side mirrors it. Opening grows equally to both sides, a moment downwards.
- **Icons come first (taak 105):** macOS fills the menu bar with icons right up to the camera and puts its "«" there when they no longer fit. The closed notch never covers either. Too little room to mirror: the right side is only as wide as the timer. Less: the right side is gone and the shape ends at the camera, without a corner bending out there (same on the left); the timer is one hover away. The left side never grows for it. After a click on "«" macOS puts the hidden icons left of the camera: then the numbers go too and only the camera is left, until the icons are folded away again. Same order as Apple's Live Activities, which drop the trailing side first. It gives way at once and comes back after 1.5 s of room (`closedWings` in `UsageCore/Notch.swift`, measured by `MenuBarRoom`). A moment's line and the open notch may cover icons for as long as they show. Not measured: long app menus on the left.
- **Closed:** the source closest to a limit, as in the menu bar. Outer left: ring (or emoji) and "26% / 35%"; outer right: the session timer. The Content setting applies here too: All, Session (no week, no timer), Icon (no numbers). Old numbers are grey without a timer; no numbers is an empty ring and "—".
- **Colour:** Stress (default) or Mono (white; old numbers stay grey). With Stress the closed notch stays calm: ring and number are `--notch-muted` below 50% session (`NotchToken.calmBelow`) and take the stress colour from 50% on. The open notch and moments always have colour. Old numbers are grey at any percentage, without the timer. Orange (`--stress-mid`) while extra usage or credits are being spent, neutral when the monthly cap is reached.
- **Open:** everything happens in the notch itself, never in a popover: the overview, a source and the settings are one black shape that grows. The menu bar high strip is the header: gear (or back and the title) left of the camera, refresh right of it.
- **Overview:** one source is one big number and its week (the week bar has the week's own stress colour); more is a row each, in the popover's order. A click opens the source: its numbers, what they are made of, trends, connection. The header names it, so the card doesn't. Free resets ("1 reset") take the plan's place in the source's colour, as on the popover's cards; on the source's own screen they stand after the plan, and Claude's open claude.ai.
- **Staying open:** pointer on it for 0.4 s opens it, 0.3 s gone closes it. After a click it stays, until a click elsewhere, on the camera, Esc (first back, then closed) or another app. It always opens on the overview.
- **Settings:** the popover's own, without Theme (the notch is always black).
- **Moments:** only when a number really changed, together with the notification, never repeated and never at start: thresholds, 100%, extra usage starting or used up, a reset (several sources share one). Always one line below the notch. None when notifications are off, in full screen or while open.
- **Reduced motion:** no spring, no sliding: the shape changes at once, the page crossfades in 0.15 s.
- **Full screen:** hidden. **Screen capture:** excluded with `sharingType = .none`; not every capturing app has to respect that, so don't promise it.

## Verifying

Open `dev/dashboard.html` in a browser, call `updateData({...})` with fake data (see `render()` for the fields), and look at 360 px wide in light and dark. For a refactor, snapshot the computed style and bounding box of every element in the main and settings views before and after (dark: copy the rules of the dark media query into the sheet), and compare. Then check the real popover after `./scripts/deploy.sh`.
