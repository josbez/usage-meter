import Foundation

// Hiding the menu bar icon while a widget shows the numbers (taak 83b, canvas W11).
// One rule: the app is never invisible.

/// Placed widgets, as WidgetKit says.
public enum WidgetPresence: Equatable {
    /// This build or macOS has no widget: nothing to hide behind.
    case unsupported
    /// Asked, no answer yet (just started).
    case unknown
    /// WidgetKit gave an error.
    case failed
    case placed(Int)
}

public func menubarIconWanted(_ settings: JSONObject) -> Bool { settings["show_menubar"] as? Bool ?? true }

/// Hidden only by choice and only while a widget is there. No answer yet keeps the
/// choice (no flash at every start); an error shows the icon, to be safe.
public func menubarIconHidden(_ settings: JSONObject, widgets: WidgetPresence) -> Bool {
    guard !menubarIconWanted(settings) else { return false }
    switch widgets {
    case .unknown: return true
    case .placed(let n): return n > 0
    case .unsupported, .failed: return false
    }
}

/// The last widget is gone while the icon was hidden: the choice goes back to shown, with a notification.
public func menubarIconMustReturn(_ settings: JSONObject, widgets: WidgetPresence) -> Bool {
    !menubarIconWanted(settings) && widgets == .placed(0)
}

extension UsageFormatter {
    /// The "Show in menu bar" row. Not while the numbers are in the notch: no icon there.
    func showMenubarSettings(_ settings: JSONObject, state: AppState, lang: String) -> JSONObject {
        let on = menubarIconWanted(settings)
        var count = 0
        if case .placed(let n) = state.widgets { count = n }
        let supported = state.widgets != .unsupported && settings["display"] as? String != "notch"
        return ["available": supported, "on": on, "enabled": !on || count > 0,
                "note": strings.t(!on || count > 0 ? "set_show_menubar_sub" : "set_show_menubar_need_widget", lang)]
    }
}
