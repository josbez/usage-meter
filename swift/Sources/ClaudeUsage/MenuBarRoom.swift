import AppKit
import UsageCore

/// How much of the menu bar is free beside the camera (taak 105). macOS 27 draws all icons
/// in one window, so other apps' icons can't be measured without the Accessibility
/// permission. Our own item's place can: an empty one, 16 pt wide, left of all others.
/// A new item always comes leftmost, so it is made again when another app may have added one.
/// Under a new name each time: macOS puts a name it knows back in its old place (measured on 27.2).
final class MenuBarRoom {
    var onChange: (() -> Void)?
    private var item: NSStatusItem?
    private var observers: [NSObjectProtocol] = []
    private var settling = false
    private var renewal: Timer?
    private var renewed = Date.distantPast
    private var apps: NSKeyValueObservation?

    init() {
        // Not didLaunchApplicationNotification: macOS doesn't post it for menu bar apps.
        apps = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            // An app adds its icon a moment after it started
            DispatchQueue.main.async { self?.renewSoon(after: 1.5) }
        }
    }

    /// Several apps at once count as one.
    func renewSoon(after delay: TimeInterval) {
        guard item != nil else { return }
        renewal?.invalidate()
        renewal = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in self?.renew() }
    }

    /// For an app that was already running and added an icon: nothing tells us.
    func renewIfOld() {
        if Date().timeIntervalSince(renewed) > 240 { renewSoon(after: 0) }
    }

    func renew() {
        remove()
        renewed = Date()
        let new = NSStatusBar.system.statusItem(withLength: 0)
        new.autosaveName = "room-\(UUID().uuidString)"
        new.button?.setAccessibilityElement(false)
        item = new
        settling = true   // it slides into place
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak new] in
            guard let self, let new, new === self.item else { return }
            self.settling = false
            self.observe(new)
            self.onChange?()
        }
    }

    func remove() {
        renewal?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    /// nil: no room, macOS hides the empty item too.
    func room(in g: NotchGeometry) -> CGFloat? {
        guard let w = item?.button?.window, w.occlusionState.contains(.visible) else { return nil }
        return g.roomRight(item: w.frame, itemScreen: w.screen?.frame)
    }

    private func observe(_ item: NSStatusItem) {
        guard let w = item.button?.window else { return }
        observers = [NSWindow.didMoveNotification, NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeScreenNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: w, queue: .main) { [weak self] _ in
                guard let self, !self.settling else { return }
                self.onChange?()
            }
        }
    }
}
