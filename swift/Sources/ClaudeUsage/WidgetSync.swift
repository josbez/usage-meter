import AppKit
import UsageCore
import WidgetKit

/// Widget (taak 83): hand the numbers to the widget extension through the App Group,
/// answer its refresh button and its clicks. The snapshot is built by
/// `widgetSnapshot` (UsageCore); this file only does the I/O. A build without the
/// extension (ad-hoc signed) has no `UMAppGroup`: then all of this does nothing.
struct WidgetSyncState {
    var lastReloadKey: Data?
    var lastReloadAt: Date?
    /// History per source, re-read at most every few minutes (it only grows per fetch).
    var history: [String: [HistoryPoint]] = [:]
    var historyReadAt: Date?
    var observing = false
    /// The widget asked for a refresh: show its icon turning until the fetch ends.
    var refreshPending = false
    /// No reloads before this: the refresh icon is turning.
    var holdUntil: Date?
}

extension AppDelegate {
    var widgetContainer: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: appGroupInfoKey) as? String, !group.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    /// Writes the snapshot (always cheap) and reloads the widget's timelines only when
    /// what it shows changed, or before its numbers would turn stale on their own:
    /// WidgetKit limits how often an app may reload.
    func syncWidget(appRunning: Bool = true, now: Date = Date()) {
        guard let dir = widgetContainer else { return }
        let limits = loadJSONObject(paths.limits), settings = self.settings, others = otherSnapshots()
        var st = state
        st.fetching = state.fetching && widget.refreshPending
        if widget.historyReadAt.map({ now.timeIntervalSince($0) > 5 * 60 }) ?? true {
            let account = limits["account_email"] as? String
            var history: [String: [HistoryPoint]] = [:]
            let ids = [claudeDesktopSource] + others.map(\.source.id)
            for id in ids {
                history[id] = readHistory(base: historyDir(for: id, paths: paths),
                                          since: now.addingTimeInterval(-70 * 86400),
                                          account: id == claudeDesktopSource ? account : nil)
            }
            widget.history = history
            widget.historyReadAt = now
        }
        let snap = UsageFormatter(strings: strings, now: now)
            .widgetSnapshot(limits: limits, settings: settings, state: st, lang: lang, others: others,
                            history: widget.history, appRunning: appRunning)
        guard let data = try? snap.encoded() else { return }
        do {
            try data.write(to: dir.appendingPathComponent(widgetSnapshotFile), options: .atomic)
        } catch {
            log("widget: writing snapshot failed: \(error)")
            return
        }
        if appRunning, let hold = widget.holdUntil {
            if now < hold { return }   // widgetRefresh syncs again when the turn is done
            widget.holdUntil = nil
        }
        // What the widget draws, without the clock fields that change on every fetch
        var key = snap
        key.writtenAt = Date(timeIntervalSince1970: 0)
        for i in key.sources.indices { key.sources[i].fetchedAt = nil }
        let keyData = try? key.encoded()
        // A refresh the user asked for always ends with a reload, also without new numbers
        let asked = widget.refreshPending && !state.fetching
        let due = asked || widget.lastReloadAt.map { now.timeIntervalSince($0) >= Double(max(snap.staleAfterMinutes - 3, 1)) * 60 } ?? true
        if keyData != widget.lastReloadKey || due {
            widget.lastReloadKey = keyData
            widget.lastReloadAt = now
            WidgetCenter.shared.reloadAllTimelines()
        }
        if !state.fetching { widget.refreshPending = false }
    }

    /// The widget's refresh button posts a Darwin notification; the app fetches.
    func observeWidgetRefresh() {
        guard widgetContainer != nil, !widget.observing, let id = Bundle.main.bundleIdentifier else { return }
        widget.observing = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(center, Unmanaged.passUnretained(self).toOpaque(), { _, observer, _, _, _ in
            guard let observer else { return }
            let me = Unmanaged<AppDelegate>.fromOpaque(observer).takeUnretainedValue()
            DispatchQueue.main.async { me.widgetRefresh(origin: "button") }
        }, widgetRefreshNotification(appBundleID: id) as CFString, nil, .deliverImmediately)
    }

    func widgetRefresh(origin: String) {
        log("widget: refresh (\(origin))")
        cookieKeys.allowRetry()
        widget.refreshPending = true
        // The button's intent turned the icon already (and reloads by itself); a link can't
        if origin == "link", let dir = widgetContainer { try? WidgetState.click(dir) { $0.turns += 1 } }
        widget.holdUntil = Date() + widgetTurnHold
        startFetch()
        syncWidget()
        if origin == "link" { WidgetCenter.shared.reloadAllTimelines() }
        DispatchQueue.main.asyncAfter(deadline: .now() + widgetTurnHold + 0.05) { [weak self] in self?.syncWidget() }
    }

    /// claudeusage://open (a click on the widget) and claudeusage://refresh (its
    /// refresh button while the app was not running: macOS starts the app first).
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            switch url.host {
            case "refresh":
                widgetRefresh(origin: "link")
            case "open":
                if iconHidden { openWindow(); break }
                if isShowingPage { break }
                if let notch, statusItem.isVisible == false { notch.openAndStay() } else { togglePopover(nil) }
            default:
                log("widget: unknown url \(url.host ?? "")")
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // The refresh button then starts the app instead of asking it
        syncWidget(appRunning: false)
    }
}
