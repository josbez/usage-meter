import AppKit
import UsageCore
import WidgetKit

/// The menu bar icon hidden while a widget is placed (taak 83b, canvas W11). When it may
/// hide is decided in UsageCore/MenubarIconHiding.swift. Without an icon there is nothing to
/// hang the popover on: the same page then shows in a window.
extension AppDelegate {
    var iconHidden: Bool {
        displayTarget(settings, hasNotch: state.hasNotch) == .menubar && menubarIconHidden(settings, widgets: state.widgets)
    }

    /// Asks WidgetKit which widgets are placed: at start, every minute and when the page opens.
    /// `confirming`: none left is asked twice, so one wrong answer doesn't undo the choice.
    func checkWidgets(confirming: Bool = false) {
        // The widget needs macOS 12
        guard #available(macOS 12, *), widgetContainer != nil else { return }
        if state.widgets == .unsupported { state.widgets = .unknown }
        // Dev build only: `-widgetCount <n>` plays a number of placed widgets
        if isDev, let n = UserDefaults.standard.string(forKey: "widgetCount").flatMap({ Int($0) }) {
            return widgetsCounted(.placed(n), confirming: confirming)
        }
        WidgetCenter.shared.getCurrentConfigurations { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let all): self?.widgetsCounted(.placed(all.count), confirming: confirming)
                case .failure(let error):
                    if self?.state.widgets != .failed { self?.log("widget: asking for placed widgets failed: \(error.localizedDescription)") }
                    self?.widgetsCounted(.failed, confirming: confirming)
                }
            }
        }
    }

    private func widgetsCounted(_ presence: WidgetPresence, confirming: Bool) {
        if menubarIconMustReturn(settings, widgets: presence) {
            guard confirming else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.checkWidgets(confirming: true) }
                return
            }
            updateSetting("show_menubar", true)
            log("menu bar icon back: no widget left")
            if notificationsEnabled {
                post(id: "menubar-back", title: strings.t("notif_menubar_back_title", lang),
                     body: strings.t("notif_menubar_back_body", lang), pct: -1)
            }
        }
        guard presence != state.widgets || iconHidden == statusItem.isVisible else { return }
        state.widgets = presence
        applyDisplay()
        if isShowingPage { pushData() }
    }

    func setShowMenubar(_ show: Bool) {
        // Off only with a widget placed: the page disables the switch, this makes sure
        if !show {
            guard case .placed(let n) = state.widgets, n > 0 else { return pushData() }
        }
        updateSetting("show_menubar", show)
        applyDisplay()   // held until the popover closes (anchor)
        pushData()
    }

    // MARK: The page in a window

    /// Opened again from Finder, Spotlight or Launchpad: without an icon this is the way back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if iconHidden { openWindow() }
        return false
    }

    func openWindow() {
        if let w = pageWindow {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        guard !popover.isShown, let vc = popover.contentViewController else { return }
        popover.contentViewController = nil
        vc.view.setFrameSize(NSSize(width: Self.popoverWidth, height: mainHeight))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.popoverWidth, height: mainHeight),
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        w.title = devMark + strings.t("app_title", lang)
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.appearance = popover.appearance
        w.contentViewController = vc
        w.setContentSize(NSSize(width: Self.popoverWidth, height: mainHeight))
        w.center()
        pageWindow = w
        state.menubarHidden = iconHidden
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        pageOpens { self.pushData(animated: true) }
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = pageWindow, notification.object as? NSWindow === w else { return }
        let vc = w.contentViewController
        w.contentViewController = nil
        pageWindow = nil
        state.menubarHidden = false
        popover.contentViewController = vc
        // The next open starts on the main view, like after the popover
        setPopoverHeight(mainHeight)
        applyDisplay()
    }

    /// The page got longer or shorter: the title bar stays where it is.
    func resizeWindow(_ w: NSWindow, height: CGFloat) {
        let top = w.frame.maxY
        w.setContentSize(NSSize(width: Self.popoverWidth, height: height))
        w.setFrameTopLeftPoint(NSPoint(x: w.frame.minX, y: top))
    }
}
