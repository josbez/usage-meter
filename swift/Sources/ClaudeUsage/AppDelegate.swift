import AppKit
import UsageCore
import UserNotifications
import WebKit

/// Native port of app.py: menu bar + popover with dashboard.html (fase 1) and
/// the usage fetch through a hidden WKWebView (fase 2, Fetching.swift),
/// notifications and history (fase 3, Notifying.swift) and in-app updates
/// (fase 4, Updater.swift).
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    static let popoverWidth: CGFloat = 360
    static let popoverMinHeight: CGFloat = 160   // the main view reports its height: one card per source (taak 55f)
    static let popoverMaxHeight: CGFloat = 860   // settings with source rows (~744, taak 59); fits a 13" screen

    let isDev = Bundle.main.bundleIdentifier?.hasSuffix(".dev") ?? true
    lazy var paths = Paths(isDev: isDev)
    var strings: Strings!
    var lang = "en"
    var state = AppState()

    var statusItem: NSStatusItem!
    var popover: NSPopover!
    var webView: WKWebView!
    var pendingTitle: String?
    var appliedTitle: String?
    var menubarPct = 0
    /// Last height the main view reported; the popover opens at it (no jump).
    var mainHeight: CGFloat = 296
    var appearanceObservation: NSKeyValueObservation?
    var timer: Timer?
    var activity: NSObjectProtocol?
    var cachedSettings: JSONObject?

    // Fetching (Fetching.swift)
    var fetchJSTemplate = ""
    var fetchWebView: WKWebView?
    var fetchNavDelegate: FetchNavDelegate?
    var fetchGeneration = 0   // a late callback from an earlier fetch must not touch this one
    var fetchMode = FetchMode.native   // first mode to try; sticks to what worked this session
    var attemptMode = FetchMode.native
    var watchdog: Timer?
    var lastCookieMtime: Date?
    var lastSessionHash: String?
    /// Cookie key in memory: one Keychain request per app start (taak 54).
    lazy var cookieKeys = CookieKeyCache(onRead: { [weak self] reason in
        self?.log("keychain: password requested (reason: \(reason.rawValue))")
    })
    var serviceChecking = false
    var serviceCheckedAt: Date?
    var raisedLimitsTriedAt: Date?
    var raisedLimitsKeyInUse = ""   // the native fetch's session key, in memory only
    var loggedUnknownStatus = Set<String>()
    var loggedWeekWindows = Set<String>()
    /// Codex as a second source (CodexFetching.swift, taak 55c).
    var codex = CodexFetchState()
    /// Claude Code with another account (ClaudeCodeFetching.swift, taak 43b).
    var claudeCode = ClaudeCodeFetchState()
    var cursor = CursorFetchState()
    /// Widget (WidgetSync.swift, taak 83).
    var widget = WidgetSyncState()
    /// Notch view (NotchController.swift, taak 88); nil while the menu bar shows the numbers.
    var notch: NotchController?
    var notchMomentState = NotchMoments()

    /// The page in a window while there is no menu bar icon (MenubarHiding.swift, taak 83b).
    var pageWindow: NSWindow?

    // Notifications (Notifying.swift)
    var notifyCenter: UNUserNotificationCenter?
    let notifyDelegate = NotificationDelegate()
    var postTestNotification = false

    // Updates (Updater.swift)
    var update: [String: String]?
    var updateChecking = false
    var updateInstalling = false
    var updateError: String?
    /// Downloaded and checked by an automatic update, waiting for a quiet moment.
    var stagedUpdate: URL?
    var askingAutoUpdate = false
    var lastNotification: Date?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let url = Bundle.main.url(forResource: "strings", withExtension: "json"),
              let strings = try? Strings(contentsOf: url)
        else {
            log("strings.json missing from the bundle")
            NSApp.terminate(nil)
            return
        }
        self.strings = strings
        if let js = Bundle.main.url(forResource: "fetch", withExtension: "js"),
           let template = try? String(contentsOf: js, encoding: .utf8) {
            fetchJSTemplate = template
        } else {
            log("fetch.js missing from the bundle")
        }
        lang = languageFrom(Locale.preferredLanguages, defaultLang: strings.defaultLang)
        let info = Bundle.main.infoDictionary ?? [:]
        state.version = info["CFBundleShortVersionString"] as? String ?? "dev"
        state.build = info["CFBundleVersion"] as? String ?? ""
        restrictLog(at: paths.log)
        log("app started (version \(state.version), language \(lang)\(isDev ? ", dev" : ""))")

        // No App Nap (deliberate, Jos 1-10-2026): the menu bar title must stay current
        // at a glance, without opening the popover. With App Nap allowed, refreshes
        // stretched to 9 minutes. Costs a few wake-ups, no memory.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "periodieke Claude-usage-refresh")

        let usedBefore = paths.usedBefore()   // before anything below writes a file
        switch migrateLimitsFile(paths) {
        case .none: break
        case .moved: log("limits moved to \(paths.limits.path)")
        case .keptNewer(let fromLegacy):
            log("limits: found old and new file, kept the \(fromLegacy ? "old (newer)" : "new") one")
        case .failed(let error): log("moving limits failed: \(error)")
        }
        setupNotifications()
        arrangeLoginItem()
        migrateMenubarIcon()
        setupStatusItem()
        setupPopover()
        checkWidgets()
        setupNotch()
        setupFetchWebView()
        observeWidgetRefresh()
        // Every source at once, then each at the refresh setting
        startFetch()
        maybeFetchCodex()
        maybeFetchClaudeCode()
        maybeFetchCursor()
        reportAutoUpdate()
        startAutoUpdate(usedBefore: usedBefore)
        maybeCheckUpdates()
        maybeCheckServiceStatus()
        // Every minute, also while the popover is open (common run loop modes).
        // A little tolerance lets macOS batch wake-ups.
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 10
        RunLoop.current.add(t, forMode: .common)
        timer = t
    }

    // MARK: - Files

    static let logDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
    static let logMaxBytes = 1_000_000

    func log(_ msg: String) {
        let line = "\(Self.logDateFormatter.string(from: Date())) \(msg)\n"
        guard let data = line.data(using: .utf8) else { return }
        appendToLog(data, at: paths.log, maxBytes: Self.logMaxBytes)
    }

    /// Read once, then from memory; only updateSetting writes the file.
    var settings: JSONObject {
        if let s = cachedSettings { return s }
        let s = loadSettings(paths.settings)
        cachedSettings = s
        return s
    }

    func updateSetting(_ key: String, _ value: Any) {
        var s = settings
        s[key] = value
        cachedSettings = nil
        do {
            try saveSettings(s, paths.settings)
            log("setting \(key): \(value)")
        } catch {
            log("saving setting failed: \(error)")
        }
    }

    var formatter: UsageFormatter { UsageFormatter(strings: strings, themeDate: devThemeDate) }

    /// `-themeDate 2027-02-07` (dev build only): show the seasonal emoji of that day.
    var devThemeDate: Date? {
        guard isDev, let day = UserDefaults.standard.string(forKey: "themeDate") else { return nil }
        return parseDate(day + "T12:00:00Z")
    }

    // MARK: - Menu bar

    func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover(_:))
        applyStatusTitle("🚀")
        observeMenubarAppearance()
    }

    /// Tells the dev build apart from the released app in the menu bar.
    var devMark: String { isDev ? "β " : "" }

    func setStatusTitle(_ text: String) {
        // The popover hangs off the middle of the status item: changing the title
        // width while it's open makes it jump. Hold it until the popover closes.
        if popover?.isShown == true {
            pendingTitle = text
            return
        }
        applyStatusTitle(text)
    }

    func showCachedTitle() {
        let t = formatter.menubarTitle(limits: loadJSONObject(paths.limits), others: otherSnapshots(),
                                       settings: settings, lang: lang)
        menubarPct = t.sessionPct
        setStatusTitle(t.title)
        notch?.update(notchContentNow())
        syncWidget()
    }

    /// Sources other than the desktop app, as last stored (usage-limits/<id>.json),
    /// only while the tool is installed and logged in on this Mac.
    /// Order: Claude Code, then Codex, then Cursor.
    func otherSnapshots() -> [SourceSnapshot] {
        var out: [SourceSnapshot] = []
        if claudeCode.api && !claudeCodeDisabled {
            out.append(claudeCodeAPISnapshot(now: Date()))
        } else if claudeCodeIsSource(desktopLimits: loadJSONObject(paths.limits)),
           let s = claudeCodeSnapshot(limits: loadJSONObject(paths.snapshotFile(claudeCodeSource)), now: Date()) {
            out.append(s)
        }
        if codexAvailable, let s = snapshot(fromJSON: loadJSONObject(paths.snapshotFile(codexSource)), sourceId: codexSource) {
            out.append(s)
        }
        if cursorInstalled, let s = snapshot(fromJSON: loadJSONObject(paths.snapshotFile(cursorSource)), sourceId: cursorSource) {
            out.append(s)
        }
        return out
    }

    func tick() {
        checkAccountSwitch()
        checkWidgets()
        maybeCheckUpdates()
        maybeAskAutoUpdate()
        maybeAutoUpdate()
        maybeCheckServiceStatus()
        // Every source at the refresh setting, also without the desktop app
        maybeFetchCodex()
        maybeFetchClaudeCode()
        maybeFetchCursor()
        if !limitsAreFresh(loadJSONObject(paths.limits), now: Date(), maxAgeMinutes: refreshMinutes(settings)) {
            startFetch()
        } else if isShowingPage {
            pushData()
        } else {
            showCachedTitle()
        }
        notch?.updateFullScreen()   // a full-screen change without a space or app change
    }

    // MARK: - Popover

    /// What dashboard.html can ask for, in the popover and in the open notch.
    static let pageMessages = [
        "refresh", "close", "quit", "uninstall", "setNotifications", "startUpdate", "setAutoUpdate",
        "setMenubarStyle", "setMenubarIcon", "setSeasonalFaces", "setAppearance", "setRefresh", "openStatusPage", "openResetsPage", "openFeedback", "resize",
        "setDisplay", "setNotchColor", "setShowMenubar", "setSourceHidden", "setBreakdownOpen", "loadTrends", "setTrendsView",
    ]

    /// The numbers are on screen: in the popover or in the open notch.
    var isShowingPage: Bool { popover?.isShown == true || pageWindow != nil || notch?.isOpen == true }

    func setupPopover() {
        popover = NSPopover()
        popover.contentSize = NSSize(width: Self.popoverWidth, height: mainHeight)
        popover.behavior = .transient
        popover.delegate = self

        let config = WKWebViewConfiguration()
        let handler = ScriptHandler(owner: self)
        for name in Self.pageMessages { config.userContentController.add(handler, name: name) }
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: Self.popoverWidth,
                                          height: mainHeight), configuration: config)
        if let html = Bundle.main.url(forResource: "dashboard", withExtension: "html") {
            webView.loadFileURL(html, allowingReadAccessTo: html.deletingLastPathComponent())
        } else {
            log("dashboard.html missing from the bundle")
        }
        let vc = NSViewController()
        vc.view = webView
        popover.contentViewController = vc
        applyAppearance()
    }

    @objc func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else if let button = statusItem.button {
            notch?.close(animated: false)
            pageWindow?.close()   // the page is in one place at a time
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            pageOpens { self.pushData(animated: true) }
        }
    }

    /// Opening, in the popover or in the notch. `show` draws what is known now; never
    /// stale numbers for long (e.g. right after waking from sleep).
    func pageOpens(show: () -> Void) {
        lang = languageFrom(Locale.preferredLanguages, defaultLang: strings.defaultLang)
        checkAccountSwitch()
        checkWidgets()
        maybeCheckUpdates()
        maybeFetchCodex()
        maybeFetchClaudeCode()
        maybeFetchCursor()
        state.otherNotchApp = state.hasNotch ? findOtherNotchApp() : nil
        show()
        if !limitsAreFresh(loadJSONObject(paths.limits), now: Date(), maxAgeMinutes: refreshMinutes(settings)) {
            startFetch()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        // The next open starts on the main view: back to its last height now.
        setPopoverHeight(mainHeight)
        if let title = pendingTitle {
            applyStatusTitle(title)
            pendingTitle = nil
        }
        applyDisplay()   // a switch to the notch made in settings
    }

    func pushData(animated: Bool = false) {
        let limits = loadJSONObject(paths.limits)
        if let win = weekWindow(limits), win.deviates {
            let key = pyIsoformatUTC(win.end)
            if !loggedWeekWindows.contains(key) {
                loggedWeekWindows.insert(key)
                log("week window differs from 7 days: \(pyIsoformatUTC(win.start)) → \(key)")
            }
        }
        guard let json = try? JSONSerialization.data(withJSONObject: pageData()),
              let text = String(data: json, encoding: .utf8) else { return }
        let fn = animated ? "openWithAnimation" : "updateData"
        webView.evaluateJavaScript("if(window.\(fn)) window.\(fn)(\(text))")
        notch?.update(notchContentNow())
    }

    func pageData() -> JSONObject {
        state.update = updateView()
        return formatter.dashboardData(limits: loadJSONObject(paths.limits), settings: settings,
                                       state: state, lang: lang, others: otherSnapshots())
    }

    /// Trends (taak 40) for one source's screen. Claude's history holds every account
    /// it saw: only the one logged in now. Six months back is plenty for the weeks.
    func pushTrends(sourceId: String) {
        let base = historyDir(for: sourceId, paths: paths)
        let account = sourceId == claudeDesktopSource ? loadJSONObject(paths.limits)["account_email"] as? String : nil
        let view = trendsView(settings), lang = self.lang, fmt = formatter
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let points = readHistory(base: base, since: Date().addingTimeInterval(-183 * 86400), account: account)
            var payload = fmt.trends(points, view: view, lang: lang)
            payload["id"] = sourceId
            guard let json = try? JSONSerialization.data(withJSONObject: payload),
                  let text = String(data: json, encoding: .utf8) else { return }
            DispatchQueue.main.async {
                let js = "if(window.setTrends) window.setTrends(\(text))"
                self?.webView.evaluateJavaScript(js)
                self?.notch?.evaluate(js)
            }
        }
    }

    func setPopoverHeight(_ height: CGFloat) {
        let h = max(Self.popoverMinHeight, min(Self.popoverMaxHeight, height.rounded(.towardZero)))
        if let w = pageWindow {
            resizeWindow(w, height: h)
        } else if popover.contentSize.height != h {
            popover.contentSize = NSSize(width: Self.popoverWidth, height: h)
        }
    }

    func applyAppearance() {
        switch settings["appearance"] as? String {
        case "light": popover.appearance = NSAppearance(named: .aqua)
        case "dark": popover.appearance = NSAppearance(named: .darkAqua)
        default: popover.appearance = nil
        }
        pageWindow?.appearance = popover.appearance
    }

    // MARK: - Messages from dashboard.html

    func handle(_ name: String, _ body: Any) {
        switch name {
        case "refresh":
            cookieKeys.allowRetry()   // a Keychain prompt the user denied may come back now
            startFetch()
            maybeCheckUpdates(manual: true)
        case "close":
            if let w = pageWindow { w.close() } else { popover.performClose(nil) }
        case "quit":
            NSApp.terminate(nil)
        case "uninstall":
            // After the message handler returns: runModal inside it would block WebKit.
            DispatchQueue.main.async { self.confirmUninstall() }
        case "setNotifications":
            let enabled = (body as? Bool) ?? ((body as? NSNumber)?.boolValue ?? false)
            updateSetting("notifications", enabled)
            log("notifications \(enabled ? "on" : "off")")
            pushData()
        case "setMenubarStyle":
            guard let style = body as? String, menubarStyles.contains(style) else { return }
            updateSetting("menubar_style", style)
            showCachedTitle()
            pushData()
        case "setMenubarIcon":
            guard let icon = body as? String, menubarIcons.contains(icon) else { return }
            updateSetting("menubar_icon", icon)
            showCachedTitle()   // held until the popover closes (anchor)
            pushData()
        case "setSeasonalFaces":
            let enabled = (body as? Bool) ?? ((body as? NSNumber)?.boolValue ?? true)
            updateSetting("seasonal_faces", enabled)
            showCachedTitle()   // held until the popover closes (anchor)
            pushData()
        case "setAppearance":
            guard let appearance = body as? String, appearanceStyles.contains(appearance) else { return }
            updateSetting("appearance", appearance)
            applyAppearance()
            pushData()
        case "setDisplay":
            guard let display = body as? String, displayChoices.contains(display) else { return }
            updateSetting("display", display)
            applyDisplay()   // the new place shows at once, the old one goes when it closes
            pushData()
        case "setShowMenubar":
            guard let show = (body as? Bool) ?? (body as? NSNumber)?.boolValue else { return }
            setShowMenubar(show)
        case "setNotchColor":
            guard let color = body as? String, notchColors.contains(color) else { return }
            updateSetting("notch_color", color)
            pushData()
        case "setRefresh":
            guard let n = (body as? NSNumber)?.intValue, refreshChoices.contains(n) else { return }
            updateSetting("refresh_minutes", n)
            // Shorter than the data's age: fetch now instead of at the next tick.
            if !limitsAreFresh(loadJSONObject(paths.limits), now: Date(), maxAgeMinutes: n) { startFetch() }
            maybeFetchCodex()
            maybeFetchClaudeCode()
            maybeFetchCursor()
            pushData()
        case "startUpdate":
            startUpdate()
        case "setAutoUpdate":
            guard let on = (body as? Bool) ?? (body as? NSNumber)?.boolValue else { return }
            updateSetting(autoUpdateKey, on)
            pushData()
        case "resize":
            // {height, main}: the main view's height is also the next opening height
            guard let msg = body as? [String: Any], let n = msg["height"] as? NSNumber else { return }
            if msg["main"] as? Bool == true { mainHeight = CGFloat(n.doubleValue) }
            setPopoverHeight(CGFloat(n.doubleValue))
        case "setBreakdownOpen":
            // {id, open}: remembered per source, so the strip opens as it was left
            guard let msg = body as? [String: Any], let id = msg["id"] as? String, isValidSourceId(id),
                  let open = msg["open"] as? Bool else { return }
            updateSetting(breakdownOpenKey, settingBreakdownOpen(breakdownOpen(settings), id: id, isOpen: open).sorted())
        case "setSourceHidden":
            // {id, hidden}: only ids of sources that exist
            guard let msg = body as? [String: Any], let id = msg["id"] as? String, isValidSourceId(id),
                  let hide = msg["hidden"] as? Bool else { return }
            let available = availableSources(claude: claudeSnapshot(limits: loadJSONObject(paths.limits), now: Date()),
                                             others: otherSnapshots(), now: Date(),
                                             hidden: hiddenSources(settings)).map(\.source.id)
            let hidden = settingSourceHidden(hiddenSources(settings), id: id, hide: hide, available: available)
            updateSetting(hiddenSourcesKey, hidden.sorted())
            // Switched back on: fresh numbers now (it wasn't fetched while hidden)
            if !hide {
                if !limitsAreFresh(loadJSONObject(paths.limits), now: Date(), maxAgeMinutes: refreshMinutes(settings)) {
                    startFetch()
                }
                maybeFetchCodex()
                maybeFetchClaudeCode()
                maybeFetchCursor()
            }
            showCachedTitle()   // held until the popover closes (anchor)
            pushData()
        case "openResetsPage":
            // Fixed URL, no argument from the page.
            NSWorkspace.shared.open(URL(string: resetsURL)!)
        case "openFeedback":
            // Fixed form URL; only version, macOS, architecture and language, no argument from the page.
            #if arch(arm64)
            let arch = "arm64"
            #else
            let arch = "x86_64"
            #endif
            NSWorkspace.shared.open(feedbackURL(version: state.version,
                                                os: macOSVersionString(ProcessInfo.processInfo.operatingSystemVersion),
                                                arch: arch, lang: lang))
        case "openStatusPage":
            guard let s = body as? String, isStatusURL(s), let url = URL(string: s) else {
                log("claude-status: link rejected: \(String(String(describing: body).prefix(80)))")
                return
            }
            NSWorkspace.shared.open(url)
        case "loadTrends":
            // {id}: the source screen opened; its history is read off the main thread
            guard let msg = body as? [String: Any], let id = msg["id"] as? String, isValidSourceId(id) else { return }
            pushTrends(sourceId: id)
        case "setTrendsView":
            // "weekly" | "daily": remembered for every source screen
            guard let view = body as? String, ["weekly", "daily"].contains(view) else { return }
            updateSetting(trendsViewKey, view)
        case "fetchResult":
            onFetchResult(body as? String ?? "")
        default:
            break
        }
    }
}

/// WKUserContentController retains its handlers: keep the delegate weak.
final class ScriptHandler: NSObject, WKScriptMessageHandler {
    weak var owner: AppDelegate?
    init(owner: AppDelegate) { self.owner = owner }

    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        owner?.handle(message.name, message.body)
    }
}
