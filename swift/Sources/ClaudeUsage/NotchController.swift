import AppKit
import UsageCore
import WebKit

/// The notch view (taak 88): a borderless panel over the menu bar, black on the black
/// notch. Closed it is drawn here; open it shows dashboard.html (#notch): the overview, a
/// source and the settings all in the notch itself, no popover. So the design system
/// keeps one source. What it shows, where it goes and when it moves is decided in
/// UsageCore/Notch.swift. Runs in the app's own process, on the snapshots the menu bar uses.
extension NSColor {
    convenience init(_ c: RGB, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: alpha)
    }
}

/// The closed notch: ring (or face) and numbers left, the session's timer right, both at
/// the outer edge. A moment is a line below. What finds no place stays away (`NotchWings`).
struct NotchDrawing {
    let content: NotchContent
    let mono: Bool
    let devMark: String
    var moment: NotchMoment?
    var wings = NotchWings(left: 0, right: 0, numbers: true, timer: true)

    private func text(_ s: String, _ weight: NSFont.Weight, _ color: NSColor, size: Double = NotchToken.textClosed) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: CGFloat(size), weight: weight),
                                                   .foregroundColor: color])
    }
    private var left: NSAttributedString {
        // The ring keeps its own source's colour while another source has its moment
        let own = NSColor(content.tone.closedRGB(mono: mono))
        let s = NSMutableAttributedString(attributedString: text(devMark + content.main, .semibold, own))
        s.append(text(content.week, .regular, NSColor(NotchToken.muted)))
        return s
    }
    private var right: NSAttributedString { text(content.timer, .regular, NSColor(NotchToken.muted)) }
    private var line: NSAttributedString? {
        moment.map { text($0.text, .semibold, $0.kind == .reset ? NSColor(NotchToken.text) : NSColor($0.tone.rgb(mono: mono)), size: NotchToken.textMoment) }
    }
    private var face: NSAttributedString? { content.face.map { text($0, .regular, .white) } }

    private static let pads = CGFloat(NotchToken.padOuter + NotchToken.padInner)
    var leftWidth: CGFloat {
        let icon = max(CGFloat(NotchToken.ring), face?.size().width.rounded(.up) ?? 0)
        return Self.pads + icon + (left.length > 0 ? CGFloat(NotchToken.gap) + left.size().width.rounded(.up) : 0)
    }
    var rightWidth: CGFloat { right.length > 0 ? Self.pads + right.size().width.rounded(.up) : 0 }
    var lineWidth: CGFloat { line.map { $0.size().width.rounded(.up) + 2 * CGFloat(NotchToken.radiusClosed) } ?? 0 }
    var drop: CGFloat { line == nil ? 0 : CGFloat(NotchToken.drop) }

    /// `strip`: the menu bar high row, with the camera in its middle.
    func draw(in strip: NSRect) {
        func put(_ s: NSAttributedString, x: CGFloat, midY: CGFloat) {
            let size = s.size()
            s.draw(at: NSPoint(x: x, y: (midY - size.height / 2).rounded()))
        }
        if let line {
            put(line, x: strip.midX - wings.shift - line.size().width / 2, midY: strip.minY - drop / 2 + 2)   // below the camera
        }
        if wings.timer { put(right, x: strip.maxX - CGFloat(NotchToken.padOuter) - right.size().width, midY: strip.midY) }
        guard wings.numbers else { return }
        var x = strip.minX + CGFloat(NotchToken.padOuter)
        if let face {
            put(face, x: x, midY: strip.midY)
            x += max(CGFloat(NotchToken.ring), face.size().width.rounded(.up))
        } else {
            drawRing(NSRect(x: x, y: strip.midY - CGFloat(NotchToken.ring) / 2, width: CGFloat(NotchToken.ring), height: CGFloat(NotchToken.ring)))
            x += CGFloat(NotchToken.ring)
        }
        put(left, x: x + CGFloat(NotchToken.gap), midY: strip.midY)
    }

    private func drawRing(_ rect: NSRect) {
        let c = NSColor(content.tone.closedRGB(mono: mono)), width = CGFloat(NotchToken.ringStroke)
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
        d.draw(in: NSRect(x: 0, y: bounds.maxY - g.notch.height, width: bounds.width, height: g.notch.height))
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
    var onMouseDown: ((NSEvent) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        onMouseDown?(event)
        super.mouseDown(with: event)
    }
}

/// The page's messages: its size and closing are the notch's, the rest is the app's.
final class NotchScriptHandler: NSObject, WKScriptMessageHandler {
    weak var notch: NotchController?
    weak var app: AppDelegate?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case "resize":
            guard let msg = message.body as? [String: Any], let h = msg["height"] as? NSNumber else { return }
            notch?.pageResized(CGFloat(h.doubleValue))
        case "close": notch?.close()
        default: app?.handle(message.name, message.body)
        }
    }
}

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }    // after a click: Esc, Tab and the arrows work
}

/// Black, cut to the notch shape (`notchShape`). Lays the strip and the page out from the
/// notch's fixed place on the screen, so nothing shifts while the panel grows.
final class NotchRootView: NSView {
    let strip = NotchStripView()
    var web: NSView?
    var geometry: NotchGeometry?
    var stripFrame = NSRect.zero    // on the screen
    var webSize = NSSize.zero
    /// The page sinks into place while it fades in.
    var contentLift: CGFloat = 0 { didSet { if contentLift != oldValue { layoutWeb() } } }
    var onHover: ((Bool) -> Void)?
    private let mask = CAShapeLayer()
    /// The visible shape, in this view's coordinates.
    var shape: CGPath? {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            mask.frame = bounds
            mask.path = shape
            CATransaction.commit()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(NotchToken.bg).cgColor
        layer?.mask = mask
        addSubview(strip)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        guard let window, let g = geometry else { return }
        let o = window.frame.origin
        strip.frame = stripFrame.offsetBy(dx: -o.x, dy: -o.y)
        layoutWeb()
    }
    private func layoutWeb() {
        guard let window, let g = geometry else { return }
        // Below the camera, also while the shape around it is not centred on it
        web?.frame = NSRect(x: (g.notch.midX - webSize.width / 2 - window.frame.origin.x).rounded(), y: g.screen.maxY - webSize.height - window.frame.origin.y + contentLift,
                            width: webSize.width, height: webSize.height)
    }
    /// The page lies over the strip, also while closed and invisible: a click is for the
    /// one that is showing.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        guard bounds.contains(p), shape?.contains(p) ?? true else { return nil }
        return strip.isHidden ? super.hitTest(point) : strip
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
    /// Invisible, on every space except a full-screen one: tells the two apart (`isFullScreen`).
    private let spaceMarker = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
                                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let root = NotchRootView(frame: .zero)
    private let web: NotchWebView
    private var geometry: NotchGeometry
    private var drawing: NotchDrawing
    private(set) var isOpen = false
    var isShowingMoment: Bool { drawing.moment != nil }
    /// Opened or used with a click: stays until a click elsewhere, Esc or another app.
    private var stays = false
    private var pageHeight: CGFloat = 200   // including the menu bar high header
    private var hoverTimer: Timer?, momentTimer: Timer?
    private var queue: [NotchMoment] = []
    private var clickMonitor: Any?
    private var hiddenForFullScreen = false
    private var removed = false
    /// The shape now and where it goes: width, and what hangs below the menu bar. The
    /// radius follows from the height. Each move starts where the shape is.
    private var width = SpringValue(0), below = SpringValue(0)
    /// How far the middle is from the camera: only while closed in a full menu bar.
    private var shift = SpringValue(0)
    private let roomMeter = MenuBarRoom()
    private var room: CGFloat?
    private var roomTimer: Timer?
    private var widthFrom = 0.0, belowFrom = 0.0, closedBelow = 0.0, openBelow = 1.0
    private var ticker: AnyObject?       // CADisplayLink (macOS 14) or Timer
    private var lastTick: CFTimeInterval = 0
    /// Closing is finished once the shape is closed: then the keyboard goes back.
    private var closing = false
    /// The closed strip fades only between open and closed, not for a moment.
    private var wasOpen = false, stripFades = false
    private var lastDt = 1.0 / 120
    private var flareNow = 0.0

    init(app: AppDelegate, geometry: NotchGeometry, content: NotchContent) {
        self.app = app
        self.geometry = geometry
        drawing = NotchDrawing(content: content, mono: app.notchMono, devMark: app.devMark)
        panel = NotchPanel(contentRect: geometry.notch, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let config = WKWebViewConfiguration()
        let handler = NotchScriptHandler()
        for name in AppDelegate.pageMessages { config.userContentController.add(handler, name: name) }
        web = NotchWebView(frame: NSRect(x: 0, y: 0, width: NotchToken.width, height: 200), configuration: config)
        super.init()
        handler.app = app
        handler.notch = self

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

        spaceMarker.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        spaceMarker.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        spaceMarker.alphaValue = 0
        spaceMarker.hasShadow = false
        spaceMarker.ignoresMouseEvents = true
        spaceMarker.hidesOnDeactivate = false
        spaceMarker.isReleasedWhenClosed = false
        spaceMarker.setAccessibilityElement(false)
        placeMarker()

        web.appearance = NSAppearance(named: .darkAqua)
        web.navigationDelegate = self
        web.alphaValue = 0
        web.onMouseDown = { [weak self] in self?.pageClicked($0) }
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
        // A click in any other app. (Mouse clicks, unlike keys, need no permission to see.)
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, !self.visibleBody.contains(NSEvent.mouseLocation) else { return }
            self.close()
        }
        apply(animated: false)
        roomMeter.onChange = { [weak self] in self?.updateRoom() }
        roomMeter.renew()
        // The marker needs a moment to appear in the window list
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.updateFullScreen() }
    }

    private func placeMarker() {
        spaceMarker.setFrameOrigin(NSPoint(x: geometry.screen.midX, y: geometry.screen.midY))
        spaceMarker.orderFrontRegardless()
    }

    func remove() {
        removed = true
        spaceMarker.orderOut(nil)
        roomMeter.remove()
        [hoverTimer, momentTimer, roomTimer].forEach { $0?.invalidate() }
        stopTicker()
        if let m = clickMonitor { NSEvent.removeMonitor(m) }
        for name in AppDelegate.pageMessages { web.configuration.userContentController.removeScriptMessageHandler(forName: name) }
        panel.orderOut(nil)
        panel.contentView = nil
    }

    // MARK: Content

    func update(_ content: NotchContent) {
        roomMeter.renewIfOld()
        if content != drawing.content || app.notchMono != drawing.mono {
            drawing = NotchDrawing(content: content, mono: app.notchMono, devMark: app.devMark, moment: drawing.moment)
            apply(animated: !app.popover.isShown)
        }
        pushPage()
    }

    func move(to g: NotchGeometry) {
        guard g != geometry else { return }
        geometry = g
        room = roomMeter.room(in: g)
        root.geometry = g
        root.strip.geometry = g
        placeMarker()
        pushPage()
        if isOpen {
            close(animated: false)   // a real close: the keyboard goes back, the page starts over
        } else {
            apply(animated: false)
        }
    }

    func evaluate(_ js: String) { web.evaluateJavaScript(js) }

    private func pushPage() {
        var notchData = app.notchPageData()
        // The page puts its header left and right of the camera
        notchData["geometry"] = ["notch": geometry.notch.width, "strip": geometry.notch.height]
        guard let json = try? JSONSerialization.data(withJSONObject: ["notch": notchData, "data": app.pageData()]),
              let text = String(data: json, encoding: .utf8) else { return }
        evaluate("if(window.updateNotch) window.updateNotch(\(text))")
    }

    func pageResized(_ height: CGFloat) {
        // Never off the screen: a longer page scrolls below its header
        let h = min(max(height, geometry.notch.height + 40), geometry.screen.height * 0.85)
        guard h != pageHeight else { return }
        pageHeight = h
        apply(animated: isOpen || ticker != nil)   // never cut a move short
    }

    // MARK: Room in the menu bar

    /// Gives way at once; takes its place back only when the room is still there after a
    /// while, so an icon that keeps changing width doesn't make it flutter.
    private func updateRoom() {
        roomTimer?.invalidate()
        let now = roomMeter.room(in: geometry)
        guard now != room else { return }
        if drawing.wings.givesWay(to: wings(now)) {
            setRoom(now)
        } else {
            roomTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.setRoom(self.roomMeter.room(in: self.geometry))
            }
        }
    }

    private func wings(_ room: CGFloat?) -> NotchWings {
        geometry.closedWings(left: drawing.leftWidth, right: drawing.rightWidth, room: room, line: drawing.lineWidth)
    }

    private func setRoom(_ r: CGFloat?) {
        room = r
        let was = drawing.wings
        apply(animated: true)
        if was != drawing.wings {
            app.log("notch: room right of the camera \(r.map { "\(Int($0)) pt" } ?? "none"), numbers \(drawing.wings.numbers ? "shown" : "hidden"), timer \(drawing.wings.timer ? "shown" : "hidden")")
        }
    }

    // MARK: Shape

    private var instant: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// On the screen, without the top corners that bend outwards, as the eye sees it.
    private var visibleBody: CGRect {
        geometry.frame(width: CGFloat(softOvershoot(width.value, target: width.target, from: widthFrom)),
                       below: CGFloat(max(0, softOvershoot(below.value, target: below.target, from: belowFrom))),
                       shift: CGFloat(shift.value))
    }
    private var progress: Double { openBelow > closedBelow ? (below.value - closedBelow) / (openBelow - closedBelow) : 0 }

    private func apply(animated: Bool) {
        let wings = wings(room)
        drawing.wings = wings
        let closedWidth = geometry.notch.width + wings.left + wings.right
        let closed = geometry.frame(width: closedWidth, below: drawing.drop, shift: wings.shift), w = geometry.openWidth(closed: closedWidth)
        root.webSize = NSSize(width: w, height: pageHeight)
        root.stripFrame = closed
        root.strip.drawing = drawing
        root.needsLayout = true
        closedBelow = Double(drawing.drop)
        openBelow = Double(pageHeight - geometry.notch.height)
        (widthFrom, belowFrom) = (width.value, below.value)
        width.target = Double(isOpen ? w : closedWidth)
        shift.target = isOpen ? 0 : Double(wings.shift)
        below.target = isOpen ? openBelow : closedBelow
        web.setAccessibilityHidden(!isOpen)
        if isOpen != wasOpen { stripFades = true }
        wasOpen = isOpen
        guard animated && !instant && panel.isVisible else {
            width.snap(); below.snap(); shift.snap()
            root.contentLift = 0
            settle(fade: animated && panel.isVisible)
            return
        }
        if !isOpen || stripFades { root.strip.isHidden = false }   // fades; at rest the page's header takes its place
        // Room for the whole move, overshoot and the current speed included
        let to = geometry.frame(width: CGFloat(width.target), below: CGFloat(below.target), shift: CGFloat(shift.target))
        let travel = max(abs(width.target - width.value) / 2, abs(below.target - below.value))
        let carry = max(abs(width.velocity) / 2, abs(below.velocity)) * NotchSpring.open.response / (2 * .pi)
        setPanel(around: visibleBody.union(to), shoulder: CGFloat(NotchToken.radiusOpen + NotchToken.flareExtra),
                 margin: CGFloat(min(travel * NotchSpring.open.overshoot, NotchToken.overshootMax) + carry).rounded(.up) + 2)
        startTicker()
    }

    private func setPanel(around body: CGRect, shoulder: CGFloat, margin: CGFloat) {
        let frame = panelFrame(around: body, shoulder: shoulder, margin: margin)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        render()
    }

    private func panelFrame(around body: CGRect, shoulder: CGFloat, margin: CGFloat) -> CGRect {
        let s = geometry.screen
        // At rest exactly the shape: no corner on a side that ends at the camera
        let left = margin == 0 ? min(shoulder, max(0, geometry.notch.minX - body.minX)) : shoulder
        let right = margin == 0 ? min(shoulder, max(0, body.maxX - geometry.notch.maxX)) : shoulder
        let minX = max(s.minX, body.minX - left - margin), maxX = min(s.maxX, body.maxX + right + margin)
        let minY = max(s.minY, body.minY - margin)
        return CGRect(x: minX.rounded(.down), y: minY.rounded(.down), width: (maxX - minX).rounded(.up), height: s.maxY - minY.rounded(.down))
    }

    /// The shape, the page and the closed strip as they are now.
    private func render() {
        let body = visibleBody
        let r = notchRadius(below: below.value, closedBelow: closedBelow, openBelow: openBelow)
        // Eased in, so the first frame of a fast move doesn't make it jump
        let flareTarget = min(NotchToken.flareExtra, NotchToken.flareGain * abs(below.velocity))
        flareNow += (flareTarget - flareNow) * min(1, lastDt / NotchToken.flareEase)
        let flare = r + (ticker != nil ? flareNow : 0)
        // A fast turn can outrun the room made for it: make more
        if ticker != nil, !panel.frame.contains(body.insetBy(dx: -CGFloat(flare), dy: 0)) {
            let f = panelFrame(around: body.union(panel.frame), shoulder: CGFloat(NotchToken.radiusOpen + NotchToken.flareExtra), margin: 8)
            if f != panel.frame { panel.setFrame(f, display: false) }
        }
        let o = panel.frame.origin
        // Ending at the camera, no corner bends over the icon beside it
        let leftWing = max(0, geometry.notch.minX - body.minX), rightWing = max(0, body.maxX - geometry.notch.maxX)
        root.shape = notchShape(body: body.offsetBy(dx: -o.x, dy: -o.y), radius: CGFloat(r), flare: min(CGFloat(flare), leftWing),
                                flareRight: min(CGFloat(flare), rightWing))
        guard ticker != nil else { return }
        let a = contentAlpha(progress: progress, opening: isOpen, now: Double(web.alphaValue), dt: lastDt)
        web.alphaValue = CGFloat(a)
        root.contentLift = CGFloat(NotchToken.contentLift * (1 - a))
        // The closed strip appears once the shape is nearly closed, and leaves at once
        let strip = stripFades ? 1 - min(max((below.value - closedBelow) / 16, 0), 1) : 1
        root.strip.alphaValue = CGFloat(isOpen ? min(Double(root.strip.alphaValue), strip) : strip)
    }

    /// At rest: the panel is exactly the shape, so nothing around it takes clicks.
    /// `fade`: Reduce motion; the shape is there at once, the page and strip crossfade.
    private func settle(fade: Bool = false) {
        stopTicker()
        stripFades = false
        flareNow = 0
        root.contentLift = 0
        root.strip.isHidden = isOpen
        if fade {
            if !isOpen { root.strip.alphaValue = 0 }
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.15
                web.animator().alphaValue = isOpen ? 1 : 0
                root.strip.animator().alphaValue = 1
            }
        } else {
            web.alphaValue = isOpen ? 1 : 0
            root.strip.alphaValue = 1
        }
        setPanel(around: visibleBody, shoulder: CGFloat(notchRadius(below: below.value, closedBelow: closedBelow, openBelow: openBelow)), margin: 0)
        if closing && !isOpen { finishClose() }
    }

    private func startTicker() {
        guard ticker == nil else { return }
        lastTick = CACurrentMediaTime()
        if #available(macOS 14, *) {
            let link = root.displayLink(target: self, selector: #selector(frame(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            ticker = link
        } else {
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick(CACurrentMediaTime()) }
            RunLoop.main.add(t, forMode: .common)
            ticker = t
        }
    }

    private func stopTicker() {
        if #available(macOS 14, *), let link = ticker as? CADisplayLink { link.invalidate() }
        (ticker as? Timer)?.invalidate()
        ticker = nil
    }

    @available(macOS 14, *)
    @objc private func frame(_ link: CADisplayLink) { tick(link.targetTimestamp) }

    private func tick(_ now: CFTimeInterval) {
        let dt = min(max(now - lastTick, 0), 1.0 / 20)
        lastTick = now
        lastDt = dt
        let spring: NotchSpring = width.target > width.value ? .width : .close
        width.step(dt, spring)
        shift.step(dt, spring)   // the same one, so each edge moves as one
        below.step(dt, below.target > belowFrom ? .open : .close)
        if width.isSettled && below.isSettled && shift.isSettled {
            width.snap(); below.snap(); shift.snap()
            settle()
        } else {
            render()
        }
    }

    // MARK: Open and close

    private func hover(_ inside: Bool) {
        hoverTimer?.invalidate()
        guard inside != isOpen, !stays, !app.popover.isShown else { return }
        hoverTimer = Timer.scheduledTimer(withTimeInterval: inside ? NotchToken.hoverDelay : NotchToken.closeDelay, repeats: false) { [weak self] _ in
            guard let self else { return }
            // The panel changes size under a still pointer: look where it really is
            let there = self.visibleBody.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation)
            if inside && there { self.open() } else if !inside && !there && !self.stays { self.close() }
        }
    }

    private func stripClicked() {
        app.popover.performClose(nil)
        openAndStay()
    }

    /// The first click keeps it open; on the camera itself a second one closes it.
    private func pageClicked(_ event: NSEvent) {
        guard isOpen else { return }
        let onNotch = geometry.notch.contains(panel.convertPoint(toScreen: event.locationInWindow))
        if stays && onNotch { close() } else { stay() }
    }

    func openAndStay() {
        open()
        stay()
    }

    private func stay() {
        guard isOpen, !stays else { return }
        stays = true
        hoverTimer?.invalidate()
        panel.makeKey()
        panel.makeFirstResponder(web)
    }

    func open() {
        guard !isOpen, panel.isVisible else { return }
        endMoment(next: false)
        isOpen = true
        closing = false
        app.pageOpens { self.pushPage() }
        apply(animated: true)
    }

    func close(animated: Bool = true) {
        hoverTimer?.invalidate()
        guard isOpen else { return }
        isOpen = false
        stays = false
        closing = true
        apply(animated: animated)   // finishClose() once the shape is closed
    }

    private func finishClose() {
        closing = false
        // Gives the keyboard back to the app the user is in
        if panel.isKeyWindow {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        evaluate("if(window.resetNotch) window.resetNotch()")   // opens on the overview again
        app.applyDisplay()   // a switch to the menu bar made in settings
    }

    // MARK: Moments

    func play(_ moments: [NotchMoment]) {
        // The numbers are on screen already, or full screen: only the notification.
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
        guard !removed else { return }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { w -> ScreenWindow? in
            guard let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return nil }
            return ScreenWindow(layer: layer, bounds: r)
        }
        let marker = list.contains { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == spaceMarker.windowNumber }
        // CGWindowList counts from the top left of the first screen
        let top = NSScreen.screens.first?.frame.maxY ?? geometry.screen.maxY
        let s = geometry.screen
        let full = isFullScreen(windows, screen: CGRect(x: s.minX, y: top - s.maxY, width: s.width, height: s.height),
                                menuBarHeight: geometry.notch.height, markerVisible: marker)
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
                // Another app, another space or a link opened from the notch
                self?.notch?.close()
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

    /// Shows the numbers where they belong now. The place a choice was made in stays until
    /// it closes; then this is called again.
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
            let hide = iconHidden
            if hide != !statusItem.isVisible, !(hide && popover.isShown) {
                statusItem.isVisible = !hide
                log("menu bar icon \(hide ? "hidden" : "shown")")
            }
            state.menubarHidden = hide && pageWindow != nil
            if let n = notch, !n.isOpen || g == nil {
                n.remove()
                notch = nil
                log("display: menu bar")
            }
        }
    }

    func notchContentNow() -> NotchContent {
        formatter.notchContent(limits: loadJSONObject(paths.limits), others: otherSnapshots(), settings: settings, lang: lang)
    }

    func notchPageData() -> JSONObject {
        formatter.notchData(limits: loadJSONObject(paths.limits), others: otherSnapshots(), settings: settings, state: state, lang: lang)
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
