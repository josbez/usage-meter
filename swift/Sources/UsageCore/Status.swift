import Foundation

// `ClaudeUsage --status` (taak 84): the numbers the popover shows, for Terminal,
// scripts and status lines. Reads only the snapshots the running app stored in
// usage-limits/: no fetch, no Keychain, no token. The output holds source names,
// plans, percentages and times only: never an account, e-mail or organization.

/// Bumped only when a field changes meaning or disappears; new fields keep it.
public let statusSchemaVersion = 1

public enum StatusExit: Int32 {
    /// At least one source has numbers younger than the popover's stale limit.
    case ok = 0
    /// No source with numbers (app never ran, nothing signed in, unknown --source).
    case noData = 1
    /// Only old numbers: the app isn't running or can't fetch.
    case stale = 2
}

/// The sources the popover would show, from the stored files, in the popover's
/// order (Claude, Claude Code, ChatGPT, Cursor). `visible` leaves out what the
/// user switched off; `available` keeps it, for `--source`.
/// `snapshotFiles` maps a source id to its file in usage-limits/ (claude-desktop
/// included); `claudeCodeConfig` is ~/.claude.json, read only for its organization
/// id, to drop Claude Code when it uses the desktop app's account (same numbers twice).
public func statusSources(snapshotFiles: [String: JSONObject], claudeCodeConfig: JSONObject,
                          settings: JSONObject, now: Date) -> (available: [SourceSnapshot], visible: [SourceSnapshot]) {
    let desktop = snapshotFiles[claudeDesktopSource] ?? [:]
    var others: [SourceSnapshot] = []
    if claudeCodeIsSeparate(claudeCodeAccount(claudeJSON: claudeCodeConfig), desktopLimits: desktop),
       let s = claudeCodeSnapshot(limits: snapshotFiles[claudeCodeSource] ?? [:], now: now) {
        others.append(s)
    }
    let known = [claudeDesktopSource, claudeCodeSource]
    let order = [codexSource, cursorSource]
    let ids = snapshotFiles.keys.filter { !known.contains($0) }
        .sorted { (order.firstIndex(of: $0) ?? order.count, $0) < (order.firstIndex(of: $1) ?? order.count, $1) }
    for id in ids {
        if let s = snapshot(fromJSON: snapshotFiles[id] ?? [:], sourceId: id) { others.append(s) }
    }
    let hidden = hiddenSources(settings)
    let available = availableSources(claude: claudeSnapshot(limits: desktop, now: now), others: others,
                                     now: now, hidden: hidden).filter(hasLimits)
    return (available, available.isEmpty ? [] : visibleSources(available, hidden: hidden))
}

public struct StatusReport {
    public let json: JSONObject
    public let text: String
    public let exit: StatusExit
}

extension UsageFormatter {
    /// The windows a line shows, as on the card: the ring's window, then the week.
    func statusWindows(_ s: SourceSnapshot) -> [UsageWindow] {
        var out = [mainWindow(s)].compactMap { $0 }
        if let w = s.window(.weekly), !out.contains(w) { out.append(w) }
        return out
    }

    func statusIsStale(_ s: SourceSnapshot, settings: JSONObject) -> Bool {
        guard let f = s.fetchedAt else { return true }
        return now.timeIntervalSince(f) / 60 > Double(staleAfterMinutes(refresh: refreshMinutes(settings)))
    }

    /// Text for people and JSON for scripts, from the same sources. Percentages
    /// are the popover's: whole numbers, 0 once a window's reset has passed.
    public func statusReport(_ sources: [SourceSnapshot], settings: JSONObject, lang: String) -> StatusReport {
        func iso(_ d: Date?) -> Any { d.map { isoString($0) } ?? NSNull() }
        var jsonSources: [JSONObject] = []
        var lines: [String] = []
        var anyFresh = false

        for s in sources {
            let stale = statusIsStale(s, settings: settings)
            if !stale { anyFresh = true }
            let plan = planLabel(s, lang)

            jsonSources.append([
                "id": s.source.id,
                "name": sourceName(s, lang),
                "plan": plan ?? NSNull(),
                "fetched_at": iso(s.fetchedAt),
                "stale": stale,
                "windows": s.windows.map { w -> JSONObject in
                    var o: JSONObject = ["id": w.id, "kind": w.kind.rawValue,
                                         "utilization": pyInt(currentUtilization(w, now: now)),
                                         "resets_at": iso(w.resetsAt.flatMap { $0 > now ? $0 : nil })]
                    if let l = w.label { o["label"] = l }
                    return o
                },
            ])

            var head = [sourceName(s, lang)]
            if let plan { head.append(plan) }
            if stale, let f = s.fetchedAt { head.append(strings.t("card_updated", lang, ["when": ageText(f, lang)])) }
            lines.append(head.joined(separator: " · "))
            for w in statusWindows(s) {
                let pct = "\(pyInt(currentUtilization(w, now: now)))%"
                let key = w.kind == .monthly ? "card_month" : w.kind == .weekly ? "card_week" : "card_session"
                var when: String? = nil
                if let r = w.resetsAt, r > now {
                    when = w.kind == .monthly ? shortDate(isoString(r), lang) : resetTime(isoString(r), lang)
                }
                let label = when.map { strings.t(key, lang, ["when": $0]) } ?? strings.t(key + "_plain", lang)
                lines.append("  " + String(repeating: " ", count: max(0, 4 - pct.count)) + pct + "  " + label)
            }
        }
        if sources.isEmpty { lines.append(strings.t("source_none", lang)) }

        let exit: StatusExit = sources.isEmpty ? .noData : anyFresh ? .ok : .stale
        let json: JSONObject = ["version": statusSchemaVersion, "generated_at": isoString(now),
                                "stale": exit != .ok, "sources": jsonSources]
        return StatusReport(json: json, text: lines.joined(separator: "\n"), exit: exit)
    }
}
