import AppKit
import UsageCore
import WebKit

/// The notch view (taak 88): a borderless panel over the menu bar, black on the black
/// notch. Closed it is drawn here; open it shows dashboard.html (#notch), so the design
/// system keeps one source. What it shows, where it goes and when it moves is decided in
/// UsageCore/Notch.swift. Runs in the app's own process, on the snapshots the menu bar uses.
extension NSColor {
    convenience init(_ c: RGB, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: alpha)
    }
}

/// The closed notch: ring (or face) and numbers left, the session's timer right.
struct NotchDrawing {
    let content: NotchContent
    let mono: Bool
    let devMark: String
    var moment: NotchMoment?

    private var color: NSColor { NSColor((moment?.tone ?? content.tone).rgb(mono: mono)) }
    private func text(_ s: String, _ weight: NSFont.Weight, _ color: NSColor, size: Double = NotchToken.textClosed) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: CGFloat(size), weight: weight),
                                                   .foregroundColor: color])
    }
    private var left: NSAttributedString {
        // The ring keeps its own source's colour while another source has its moment
        let own = NSColor(content.tone.rgb(mono: mono))
        let s = NSMutableAttributedString(attributedString: text(devMark + content.main, .semibold, own))
        s.append(text(content.week, .regular, NSColor(NotchToken.muted)))
        return s
    }
    private var right: NSAttributedString {
        if let m = moment, !m.isDrop { return text(m.text, .semibold, color) }
        return text(content.timer, .regular, NSColor(NotchToken.muted))
    }
    private var line: NSAttributedString? {
        moment.flatMap { $0.isDrop ? text($0.text, .semibold, NSColor(NotchToken.text), size: NotchToken.textMoment) : nil }
    }
    private var face: NSAttributedString? { content.face.map { text($0, .regular, .white) } }

    private static let pads = CGFloat(NotchToken.padOuter + NotchToken.padInner)
    var leftWidth: CGFloat {
        let icon = max(CGFloat(NotchToken.ring), face?.size().width.rounded(.up) ?? 0)
        return Self.pads + icon + (left.length > 0 ? CGFloat(NotchToken.gap) + left.size().width.rounded(.up) : 0)
    }
    /// Nothing to say on the right: no wing there, only the rounded corner's worth.
    var rightWidth: CGFloat {
        right.length > 0 ? Self.pads + right.size().width.rounded(.up) : CGFloat(NotchToken.radiusClosed)
    }
    var drop: CGFloat { line == nil ? 0 : CGFloat(NotchToken.drop) }

    /// `strip`: the menu bar high row; `notchWidth`: the gap between the wings.
    func draw(in strip: NSRect, notchWidth: CGFloat) {
        func put(_ s: NSAttributedString, x: CGFloat, midY: CGFloat) {
            let size = s.size()
            s.draw(at: NSPoint(x: x, y: (midY - size.height / 2).rounded()))
        }
        var x = strip.minX + CGFloat(NotchToken.padOuter)
        if let face {
            put(face, x: x, midY: strip.midY)
            x += max(CGFloat(NotchToken.ring), face.size().width.rounded(.up))
        } else {
            drawRing(NSRect(x: x, y: strip.midY - CGFloat(NotchToken.ring) / 2, width: CGFloat(NotchToken.ring), height: CGFloat(NotchToken.ring)))
            x += CGFloat(NotchToken.ring)
        }
        put(left, x: x + CGFloat(NotchToken.gap), midY: strip.midY)
        put(right, x: strip.minX + leftWidth + notchWidth + CGFloat(NotchToken.padInner), midY: strip.midY)
        if let line {
            put(line, x: strip.minX + leftWidth + (notchWidth - line.size().width) / 2, midY: strip.minY - drop / 2 + 2)
        }
    }

    private func drawRing(_ rect: NSRect) {
        let c = NSColor(content.tone.rgb(mono: mono)), width = CGFloat(NotchToken.ringStroke)
        let center = NSPoint(x: rect.midX, y: rect.midY), radius = (rect.width - width) / 2 - 0.5
        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        track.lineWidth = width
        c.withAlphaComponent(CGFloat(NotchToken.track)).setStroke()
        track.stroke()
        guard content.fraction > 0 else { return }
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 360 * CGFloat(content.fraction), clockwise: true)
        arc.lineWidth = width
        arc.lineCapStyle = content.fraction < 1 ? .round : .butt
        c.setStroke()
        arc.stroke()
    }
}

/// One button for VoiceOver and the mouse: the closed notch.
final class NotchStripView: NSView {
    var drawing: NotchDrawing? { didSet { needsDisplay = true } }
    var geometry: NotchGeometry?
    var onClick: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        guard let d = drawing, let g = geometry else { return }
        d.draw(in: NSRect(x: 0, y: bounds.maxY - g.notch.height, width: bounds.width, height: g.notch.height), notchWidth: g.notch.width)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { drawing?.content.label }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}

/// A click in the open notch counts at once, also while another app is active.
final class NotchWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }    // after a click: Esc closes it
}

/// Black, only its bottom corners round. Lays the strip and the page out from the notch's
/// fixed place on the screen, so nothing shifts while the panel grows.
final class NotchRootView: NSView {
    let strip = NotchStripView()
    let anchor = NSView()
    var web: NSView?
    var geometry: NotchGeometry?
    var stripFrame = NSRect.zero    // on the screen
    var webSize = NSSize.zero
    var onHover: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(NotchToken.bg).cgColor
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        layer?.masksToBounds = true
        addSubview(anchor)
        addSubview(strip)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        guard let window, let g = geometry else { return }
        let o = window.frame.origin
        strip.frame = stripFrame.offsetBy(dx: -o.x, dy: -o.y)
        anchor.frame = g.notch.offsetBy(dx: -o.x, dy: -o.y)
        web?.frame = NSRect(x: ((bounds.width - webSize.width) / 2).rounded(), y: g.notch.minY - webSize.height - o.y,
                            width: webSize.width, height: webSize.height)
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

final class NotchController: NSObject {
    private unowned let app: AppDelegate
    private let panel: NotchPanel
    private let root = NotchRootView(frame: .zero)
    private let web: NotchWebView
    private var geometry: NotchGeometry
    private var drawing: NotchDrawing
    private var isOpen = false
    private var pageHeight: CGFloat = 200
    private var hoverTimer: Timer?, momentTimer: Timer?
    private var queue: [NotchMoment] = []
    private var keyMonitor: Any?
    private var hiddenForFullScreen = false

    /// The popover hangs off the notch itself, which never moves or changes width.
    var popoverAnchor: NSView { root.anchor }

    init(app: AppDelegate, geometry: NotchGeometry, content: NotchContent) {
        self.app = app
        self.geometry = geometry
        drawing = NotchDrawing(content: content, mono: app.notchMono, devMark: app.devMark)
        panel = NotchPanel(contentRect: geometry.notch, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let config = WKWebViewConfiguration()
        let handler = ScriptHandler(owner: app)
        for name in ["notchOpen", "notchResize"] { config.userContentController.add(handler, name: name) }
        web = NotchWebView(frame: NSRect(x: 0, y: 0, width: NotchToken.widthOne, height: 200), configuration: config)
        super.init()

        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.appearance = NSAppearance(named: .darkAqua)
        // Left out of screenshots and screen sharing where the capturing app respects it.
        // Dev build: `-notchCapture YES` keeps it visible, to look at it in a screenshot.
        panel.sharingType = app.isDev && UserDefaults.standard.bool(forKey: "notchCapture") ? .readOnly : .none

        web.appearance = NSAppearance(named: .darkAqua)
        web.navigationDelegate = self
        web.alphaValue = 0
        root.web = web
        root.addSubview(web)
        root.geometry = geometry
        root.strip.geometry = geometry
        root.strip.onClick = { [weak self] in self?.stripClicked() }
        root.onHover = { [weak self] in self?.hover($0) }
        panel.contentView = root
        if let html = Bundle.main.url(forResource: "dashboard", withExtension: "html"),
           let url = URL(string: html.absoluteString + "#notch") {
            web.loadFileURL(url, allowingReadAccessTo: html.deletingLastPathComponent())
        }
        // Esc, once a click made the panel key. (Seeing keys without that needs a permission.)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.keyCode == 53, self.panel.isKeyWindow, self.isOpen else { return e }
            self.close()
            return nil
        }
        apply(animated: false)
        updateFullScreen()
    }

    func remove() {
        [hoverTimer, momentTimer].forEach { $0?.invalidate() }
        if let k = keyMonitor { NSEvent.removeMonitor(k) }
        for name in ["notchOpen", "notchResize"] { web.configuration.userContentController.removeScriptMessageHandler(forName: name) }
        panel.orderOut(nil)
        panel.contentView = nil
    }

    // MARK: Content

    /// Also under an open popover: that hangs from the notch itself, which stays put
    /// whatever the wings do, so a choice in settings shows at once.
    func update(_ content: NotchContent) {
        if content != drawing.content || app.notchMono != drawing.mono {
            drawing = NotchDrawing(content: content, mono: app.notchMono, devMark: app.devMark, moment: drawing.moment)
            apply(animated: !isOpen && !app.popover.isShown)
        }
        pushPage()
    }

    func popoverClosed() {
        DispatchQueue.main.async { [weak self] in self?.yieldKeyboard() }
    }

    func move(to g: NotchGeometry) {
        guard g != geometry else { return }
        geometry = g
        root.geometry = g
        root.strip.geometry = g
        isOpen = false
        apply(animated: false)
    }

    private func pushPage() {
        guard let json = try? JSONSerialization.data(withJSONObject: app.notchPageData()),
              let text = String(data: json, encoding: .utf8) else { return }
        let width = CGFloat(app.notchSourceCount > 1 ? NotchToken.widthMore : NotchToken.widthOne)
        root.webSize.width = max(width, closedFrame(drawing).width)
        root.needsLayout = true
        web.evaluateJavaScript("if(window.updateNotch) window.updateNotch(\(text))")
    }

    func pageResized(_ height: CGFloat) {
        let h = min(max(height, 40), 700)
        guard h != pageHeight || root.webSize.height != h else { return }
        pageHeight = h
        root.webSize.height = h
        root.needsLayout = true
        if isOpen { apply(animated: true) }
    }

    // MARK: Shape

    private func closedFrame(_ d: NotchDrawing) -> NSRect {
        geometry.closed(left: d.leftWidth, right: d.rightWidth, drop: d.drop)
    }

    private var instant: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func apply(animated: Bool) {
        let closed = closedFrame(drawing)
        root.stripFrame = closed
        root.strip.drawing = drawing
        root.needsLayout = true
        let target = isOpen ? geometry.open(width: root.webSize.width, closedWidth: closed.width, height: pageHeight) : closed
        let radius = CGFloat(isOpen ? NotchToken.radiusOpen : NotchToken.radiusClosed)
        root.strip.alphaValue = isOpen ? 0 : 1
        guard animated && !instant && panel.isVisible else {
            panel.setFrame(target, display: true)
            root.layer?.cornerRadius = radius
            web.alphaValue = isOpen ? 1 : 0
            return
        }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = NotchToken.openDuration
            c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            c.allowsImplicitAnimation = true
            panel.animator().setFrame(target, display: true)
            root.layer?.cornerRadius = radius
            web.animator().alphaValue = isOpen ? 1 : 0
        }
    }

    // MARK: Open and close

    private func hover(_ inside: Bool) {
        hoverTimer?.invalidate()
        guard inside != isOpen, !app.popover.isShown else { return }
        hoverTimer = Timer.scheduledTimer(withTimeInterval: inside ? NotchToken.hoverDelay : NotchToken.closeDelay, repeats: false) { [weak self] _ in
            guard let self else { return }
            // The panel changes size under a still pointer: look where it really is
            let there = self.panel.frame.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation)
            if inside && there { self.open() } else if !inside && !there { self.close() }
        }
    }

    private func stripClicked() {
        if app.popover.isShown { app.popover.performClose(nil); return }
        if isOpen { openPopover(source: nil) } else { open(); panel.makeKey() }
    }

    func open() {
        guard !isOpen, !app.popover.isShown, panel.isVisible else { return }
        endMoment(next: false)
        isOpen = true
        pushPage()
        apply(animated: true)
    }

    func close(animated: Bool = true) {
        hoverTimer?.invalidate()
        guard isOpen else { return }
        isOpen = false
        apply(animated: animated)
        DispatchQueue.main.asyncAfter(deadline: .now() + (animated && !instant ? NotchToken.openDuration : 0)) { [weak self] in
            self?.yieldKeyboard()
        }
    }

    /// Gives the keyboard back to the app the user is in. Never under an open popover:
    /// it hangs from this panel and would go with it.
    private func yieldKeyboard() {
        guard !isOpen, panel.isKeyWindow, !app.popover.isShown else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    /// "" = the overview.
    func openPopover(source: String?) {
        close(animated: false)
        app.showPopover(source: source.flatMap { $0.isEmpty ? nil : $0 })
    }

    // MARK: Moments

    func play(_ moments: [NotchMoment]) {
        // Open, or the popover is: the numbers are on screen already. Full screen: only the notification.
        guard !moments.isEmpty, panel.isVisible, !isOpen, !app.popover.isShown else { return }
        for m in moments {
            app.log("notch: moment \(m.kind)")
            if let now = drawing.moment, now.kind == .reset, m.kind == .reset {
                show(queueMoment(m, in: [now], formatter: app.formatter, lang: app.lang)[0])
            } else {
                queue = queueMoment(m, in: queue, formatter: app.formatter, lang: app.lang)
            }
        }
        if drawing.moment == nil { endMoment(next: true) }
    }

    private func show(_ m: NotchMoment) {
        drawing.moment = m
        apply(animated: true)
        momentTimer?.invalidate()
        momentTimer = Timer.scheduledTimer(withTimeInterval: m.duration, repeats: false) { [weak self] _ in self?.endMoment(next: true) }
    }

    private func endMoment(next: Bool) {
        momentTimer?.invalidate()
        if !next { queue = [] }
        if !queue.isEmpty { show(queue.removeFirst()); return }
        guard drawing.moment != nil else { return }
        drawing.moment = nil
        apply(animated: true)
    }

    // MARK: Full screen

    func updateFullScreen() {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { w -> ScreenWindow? in
            guard let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return nil }
            return ScreenWindow(layer: layer, bounds: r)
        }
        // CGWindowList counts from the top left of the first screen
        let top = NSScreen.screens.first?.frame.maxY ?? geometry.screen.maxY
        let s = geometry.screen
        let full = isFullScreen(windows, screen: CGRect(x: s.minX, y: top - s.maxY, width: s.width, height: s.height),
                                menuBarHeight: geometry.notch.height, desktopLevel: Int(CGWindowLevelForKey(.desktopIconWindow)))
        if full != hiddenForFullScreen { app.log("notch: full screen \(full ? "on, hidden" : "off")") }
        hiddenForFullScreen = full
        if full {
            close(animated: false)
            endMoment(next: false)
            panel.orderOut(nil)
        } else if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }
}

extension NotchController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { pushPage() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
}

// MARK: - App side: menu bar or notch, never both

extension AppDelegate {
    var notchMono: Bool { settings["notch_color"] as? String == "mono" }

    func currentNotch() -> NotchGeometry? {
        guard #available(macOS 12, *) else { return nil }
        for s in NSScreen.screens {
            if let g = NotchGeometry(screen: s.frame, left: s.auxiliaryTopLeftArea, right: s.auxiliaryTopRightArea,
                                     safeTop: s.safeAreaInsets.top) { return g }
        }
        return nil
    }

    func setupNotch() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.notch?.updateFullScreen()
                // The window list settles a moment after the space changed
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self?.notch?.updateFullScreen() }
            }
        }
        applyDisplay()
        if isDev, let demo = UserDefaults.standard.string(forKey: "notchMoment") { demoMoments(demo) }
    }

    private func screensChanged() {
        if popover.isShown { popover.performClose(nil) }
        applyDisplay()
    }

    /// Shows the numbers where they belong now. While the popover is open the place it
    /// hangs from stays until it closes (`popoverDidClose` calls this again).
    func applyDisplay() {
        let g = currentNotch()
        state.hasNotch = g != nil
        let target = displayTarget(settings, hasNotch: g != nil)
        if target == .notch, let g {
            if let n = notch { n.move(to: g) } else {
                notch = NotchController(app: self, geometry: g, content: notchContentNow())
                log("display: notch")
            }
            if !popover.isShown { statusItem.isVisible = false }
        } else {
            // Always set: macOS remembers a hidden item across starts
            if !statusItem.isVisible { statusItem.isVisible = true }
            if notch != nil, !popover.isShown {
                notch?.remove()
                notch = nil
                log("display: menu bar")
            }
        }
    }

    func notchContentNow() -> NotchContent {
        formatter.notchContent(limits: loadJSONObject(paths.limits), others: otherSnapshots(), settings: settings, lang: lang)
    }

    func notchPageData() -> JSONObject {
        let data = formatter.notchData(limits: loadJSONObject(paths.limits), others: otherSnapshots(), settings: settings, state: state, lang: lang)
        notchSourceCount = (data["sources"] as? [Any])?.count ?? 0
        return data
    }

    /// Other running apps that use the notch: said in settings, nothing is done about it.
    func findOtherNotchApp() -> String? {
        NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier.flatMap { otherNotchApps[$0] } }.first
    }

    /// After every fetch of a source, with the notifications of that fetch.
    func notchMoments(_ s: SourceSnapshot, alerts: [NotchAlert], quiet: Bool) {
        let due = notchMomentState.after(s, alerts: alerts, shownId: notchContentNow().sourceId, formatter: formatter, lang: lang)
        guard let notch, !quiet else { return }
        notch.update(notchContentNow())
        notch.play(due)
    }

    /// Dev build only: `-notchMoment all` plays one of each, to look at them.
    private func demoMoments(_ kind: String) {
        let t = strings!, l = lang
        let all: [(String, NotchMoment)] = [
            ("threshold", NotchMoment(kind: .threshold, names: ["Claude"], text: t.t("notch_session", l, ["pct": 80, "when": t.t("in_hm", l, ["h": 1, "m": 10])]), tone: .stress(80))),
            ("extra", NotchMoment(kind: .extraStarted, names: ["Claude"], text: t.t("notch_extra", l, ["amount": "€0.40"]), tone: .extra)),
            ("cap", NotchMoment(kind: .capReached, names: ["Claude"], text: t.t("breakdown_cap_reached", l), tone: .neutral)),
            ("reset", NotchMoment(kind: .reset, names: ["Claude"], text: t.t("notch_reset", l, ["source": "Claude"]), tone: .stress(0))),
        ]
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            self?.notch?.play(all.filter { kind == "all" || kind == $0.0 }.map(\.1))
        }
    }
}
