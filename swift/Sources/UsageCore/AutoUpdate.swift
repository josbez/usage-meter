import Foundation

// Automatic updates (taak 107), the pure part: whether to install now, what to ask on
// the first start, and how the last automatic update ended. Updater.swift does the work.

/// A release waits this long before it installs itself. An update is one-way, so this is
/// the time to notice a broken release and replace it.
public let autoUpdateDelay: TimeInterval = 24 * 3600
/// One version is tried automatically at most this often.
public let autoUpdateRetryInterval: TimeInterval = 24 * 3600
/// GitHub must have confirmed the release this recently, so a withdrawn or replaced
/// one is never installed from memory.
public let autoUpdateConfirmInterval: TimeInterval = 3600

public let autoUpdateKey = "auto_update"

/// The setting: true, false, or nil while the user has not chosen yet.
public func autoUpdateChoice(_ settings: JSONObject) -> Bool? {
    isJSONBool(settings[autoUpdateKey]) ? settings[autoUpdateKey] as? Bool : nil
}

public func autoUpdateOn(_ settings: JSONObject) -> Bool {
    autoUpdateChoice(settings) == true && truthy(settings["update_check"])
}

public enum AutoUpdateStart: Equatable {
    case keep       // chosen before
    case turnOn     // new on this Mac
    case ask        // used before without this choice: ask once
}

/// `usedBefore`: the app already had files on this Mac when it started.
public func autoUpdateStart(_ settings: JSONObject, usedBefore: Bool) -> AutoUpdateStart {
    if autoUpdateChoice(settings) != nil { return .keep }
    return usedBefore ? .ask : .turnOn
}

public enum AutoUpdateStep: Equatable {
    case wait
    case confirm    // ask GitHub again first
    case install
}

/// What to do now with `release`, the newest one known. `quiet`: nothing of the app is on
/// screen and nothing is running. `state`: usage-tracker-update.json.
public func autoUpdateStep(enabled: Bool, release: [String: String]?, current: String,
                           state: JSONObject, now: Date, quiet: Bool) -> AutoUpdateStep {
    guard enabled, quiet, let release, let version = release["version"], isNewer(version, than: current),
          let published = release["published_at"].flatMap(parseDate),
          now.timeIntervalSince(published) >= autoUpdateDelay
    else { return .wait }
    if let tried = state["auto_attempt"] as? JSONObject, tried["version"] as? String == version,
       let at = (tried["at"] as? String).flatMap(parseDate), now.timeIntervalSince(at) < autoUpdateRetryInterval {
        return .wait
    }
    if let at = (state["latest_confirmed"] as? String).flatMap(parseDate) {
        let age = now.timeIntervalSince(at)
        if age >= 0 && age < autoUpdateConfirmInterval { return .install }
    }
    // A failed check counts as a check: without a network at most once an hour
    return updateCheckDue(state, now: now, interval: autoUpdateConfirmInterval) ? .confirm : .wait
}

public enum AutoUpdateOutcome: Equatable {
    case updated(version: String, from: String, url: String)
    case failed(version: String)
}

/// How the automatic update ended that was noted right before the swap; nil: there was none.
public func autoUpdateOutcome(_ state: JSONObject, current: String) -> AutoUpdateOutcome? {
    guard let noted = state["auto_swap"] as? [String: String], let version = noted["version"] else { return nil }
    guard parseVersion(version) != nil, parseVersion(version) == parseVersion(current) else { return .failed(version: version) }
    return .updated(version: version, from: noted["from"] ?? "", url: noted["url"] ?? "")
}
