import AppKit
import UsageCore

/// In-app updates (port of updater.py + the update part of app.py): check GitHub,
/// download, verify (Ed25519 signature, bundle id, version, code signature),
/// stage, then swap the bundle from a detached script with rollback and restart.
///
/// The expected bundle id is our own: the dev build only ever updates to a dev
/// build, never to the released app. `--update-feed <url>` (dev build only)
/// points the check at a local release JSON for end-to-end tests; without it
/// the dev build doesn't check at all (`updateCheckAllowed`).
extension AppDelegate {
    static let workPrefix = "claudeusage-update-"

    /// `--update-feed <url>`, dev build only.
    var devUpdateFeed: URL? {
        guard isDev, let i = CommandLine.arguments.firstIndex(of: "--update-feed"),
              i + 1 < CommandLine.arguments.count else { return nil }
        return URL(string: CommandLine.arguments[i + 1])
    }

    var isBundled: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// `manual`: from the refresh button, due after 5 min instead of a day (taak 53).
    /// `confirming`: before an automatic update, due after an hour.
    func maybeCheckUpdates(manual: Bool = false, confirming: Bool = false) {
        guard isBundled, !updateChecking, !updateInstalling, truthy(settings["update_check"]),
              updateCheckAllowed(isDev: isDev, hasFeed: devUpdateFeed != nil) else { return }
        let stored = loadJSONObject(paths.updateState)
        if update == nil, let latest = stored["latest"] as? [String: String],
           isNewer(latest["version"] ?? "", than: state.version) {
            update = latest   // remembered from an earlier check, no network needed
        }
        let interval = manual ? manualUpdateCheckInterval : confirming ? autoUpdateConfirmInterval : updateCheckInterval
        if !updateCheckDue(stored, now: Date(), interval: interval) {
            if manual { log("update check skipped: previous check < \(Int(interval / 60)) min ago") }
            return
        }
        updateChecking = true
        let feed = devUpdateFeed ?? updateAPIURL
        let strings = self.strings!
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var release: [String: String]? = nil
            var failure: UpdateError? = nil
            do {
                let data = try Self.curl(feed, timeout: 20, strings: strings)
                guard let obj = try? JSONSerialization.jsonObject(with: data) else {
                    throw UpdateError("bad_response", strings: strings)
                }
                release = parseRelease(obj)
            } catch let e as UpdateError {
                failure = e
            } catch {
                failure = UpdateError("unexpected", ["detail": "\(error)"], strings: strings)
            }
            DispatchQueue.main.async { self?.onUpdateChecked(release, failure) }
        }
    }

    func onUpdateChecked(_ release: [String: String]?, _ error: UpdateError?) {
        updateChecking = false
        var stored = loadJSONObject(paths.updateState)
        stored["last_check"] = pyIsoformatUTC(Date())
        if let error {
            log("update check failed: \(error)")
        } else {
            stored["latest"] = release ?? NSNull()
            stored["latest_confirmed"] = stored["last_check"]
            if let release, let version = release["version"], isNewer(version, than: state.version) {
                update = release
                // One that installs itself is only announced afterwards, or when that fails
                if !(autoUpdateOn(settings) && canAutoUpdate(release)) { announceUpdate(version, &stored) }
            } else {
                update = nil
            }
        }
        do {
            try saveJSONObject(stored, to: paths.updateState)
        } catch {
            log("saving update status failed: \(error)")
        }
        pushData()
        maybeAutoUpdate()
    }

    /// "Version x is available", once per version.
    func announceUpdate(_ version: String, _ stored: inout JSONObject) {
        guard stored["notified_version"] as? String != version else { return }
        stored["notified_version"] = version
        log("update available: \(version)")
        if notificationsEnabled {
            post(id: "update-\(version)",
                 title: strings.t("notif_update_title", lang, ["version": version]),
                 body: strings.t("notif_update_body", lang), pct: -1)
        }
    }

    // MARK: - Automatic updates (taak 107; when: AutoUpdate.swift)

    /// First start: on for a new user, one question for everyone else.
    func startAutoUpdate(usedBefore: Bool) {
        guard isBundled else { return }
        switch autoUpdateStart(settings, usedBefore: usedBefore) {
        case .keep: break
        case .turnOn: updateSetting(autoUpdateKey, true)
        case .ask: DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.maybeAskAutoUpdate() }
        }
    }

    /// Asked once, at a quiet moment; the answer is a setting like any other.
    func maybeAskAutoUpdate() {
        guard isBundled, truthy(settings["update_check"]), autoUpdateChoice(settings) == nil,
              !askingAutoUpdate, isQuiet else { return }
        askingAutoUpdate = true
        // From the run loop, not from the main queue or the timer: those would stand still
        // behind the dialog, and nobody may be there to answer it.
        RunLoop.main.perform { [weak self] in
            guard let self else { return }
            defer { self.askingAutoUpdate = false }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = self.strings.t("alert_auto_update_title", self.lang)
            alert.informativeText = self.strings.t("alert_auto_update_body", self.lang)
            alert.addButton(withTitle: self.strings.t("btn_auto_update", self.lang))
            alert.addButton(withTitle: self.strings.t("btn_auto_update_no", self.lang))
            self.updateSetting(autoUpdateKey, alert.runModal() == .alertFirstButtonReturn)
        }
    }

    /// Nothing of the app is on screen and nothing is running.
    var isQuiet: Bool {
        !isShowingPage && notch?.isShowingMoment != true && NSApp.modalWindow == nil && !state.fetching
            && lastNotification.map { Date().timeIntervalSince($0) > 30 } ?? true
    }

    /// Without its release date or the right to replace the app it stays a click.
    func canAutoUpdate(_ release: [String: String]) -> Bool {
        release["published_at"].flatMap(parseDate) != nil
            && FileManager.default.isWritableFile(atPath: Bundle.main.bundleURL.deletingLastPathComponent().path)
    }

    func maybeAutoUpdate() {
        if let staged = stagedUpdate {
            if !autoUpdateOn(settings) {   // switched off while it waited
                stagedUpdate = nil
                updateInstalling = false
                try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
                log("automatic update dropped: switched off")
                pushData()
            } else if isQuiet {
                stagedUpdate = nil
                swapAndRestart(staged, auto: true)
            }
            return
        }
        guard isBundled, !updateChecking, !updateInstalling, let release = update, canAutoUpdate(release) else { return }
        var stored = loadJSONObject(paths.updateState)
        switch autoUpdateStep(enabled: autoUpdateOn(settings), release: release, current: state.version,
                              state: stored, now: Date(), quiet: isQuiet) {
        case .wait: break
        case .confirm: maybeCheckUpdates(confirming: true)
        case .install:
            // Noted first: whatever goes wrong, not again within a day
            stored["auto_attempt"] = ["version": release["version"] ?? "", "at": pyIsoformatUTC(Date())]
            guard saveUpdateState(stored) else { return }
            install(release, auto: true)
        }
    }

    func saveUpdateState(_ stored: JSONObject) -> Bool {
        do {
            try saveJSONObject(stored, to: paths.updateState)
            return true
        } catch {
            log("saving update status failed: \(error)")
            return false
        }
    }

    /// After the restart: one notification with a link to what's new, or the button is back.
    func reportAutoUpdate() {
        var stored = loadJSONObject(paths.updateState)
        guard let outcome = autoUpdateOutcome(stored, current: state.version) else { return }
        stored["auto_swap"] = nil
        switch outcome {
        case .updated(let version, let from, let url):
            log("updated automatically from \(from) to \(version)")
            if notificationsEnabled {
                post(id: "updated-\(version)", title: strings.t("notif_updated_title", lang, ["version": version]),
                     body: strings.t("notif_updated_body", lang), pct: -1, url: url, silent: true)
            }
        case .failed(let version):
            log("automatic update to \(version) did not succeed, still on \(state.version)")
            announceUpdate(version, &stored)
        }
        _ = saveUpdateState(stored)
    }

    /// What the settings view shows (app.py _update_view).
    func updateView() -> JSONObject? {
        guard let update else { return nil }
        let s = updateInstalling ? "working" : (updateError != nil ? "error" : "available")
        return ["version": update["version"] ?? "", "state": s, "message": updateError ?? ""]
    }

    func startUpdate() {
        guard let release = update, !updateInstalling, let version = release["version"] else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = strings.t("alert_install_title", lang, ["version": version])
        alert.informativeText = strings.t("alert_install_body", lang, ["current": state.version])
        alert.addButton(withTitle: strings.t("btn_update", lang))
        alert.addButton(withTitle: strings.t("btn_later", lang))
        let htmlURL = release["html_url"].flatMap { $0.isEmpty ? nil : URL(string: $0) }
        if htmlURL != nil { alert.addButton(withTitle: strings.t("btn_whats_new", lang)) }
        let choice = alert.runModal()
        if choice == .alertThirdButtonReturn, let url = htmlURL {
            NSWorkspace.shared.open(url)
            return
        }
        guard choice == .alertFirstButtonReturn else { return }

        install(release, auto: false)
    }

    /// `auto`: no dialogs, and the swap waits for a quiet moment.
    func install(_ release: [String: String], auto: Bool) {
        log("\(auto ? "automatic update" : "update") to \(release["version"] ?? "?") started")
        updateInstalling = true
        updateError = nil
        pushData()
        let current = state.version
        let expectedID = Bundle.main.bundleIdentifier ?? ""
        let strings = self.strings!
        DispatchQueue.global(qos: auto ? .utility : .userInitiated).async { [weak self] in
            do {
                let staged = try Self.downloadAndStage(release, current: current, bundleID: expectedID,
                                                       strings: strings)
                DispatchQueue.main.async { self?.onUpdateStaged(staged, nil, auto: auto) }
            } catch let e as UpdateError {
                DispatchQueue.main.async { self?.onUpdateStaged(nil, e, auto: auto) }
            } catch {
                let e = UpdateError("unexpected", ["detail": "\(error)"], strings: strings)
                DispatchQueue.main.async { self?.onUpdateStaged(nil, e, auto: auto) }
            }
        }
    }

    func onUpdateStaged(_ staged: URL?, _ error: UpdateError?, auto: Bool) {
        guard let staged, error == nil else {
            let e = error ?? UpdateError("unexpected", ["detail": "?"], strings: strings)
            let message = e.message(lang)
            updateInstalling = false
            if auto {   // no dialog: the button in settings is there again
                log("automatic update failed: \(e)")
                var stored = loadJSONObject(paths.updateState)
                stored["auto_swap"] = nil
                if let version = update?["version"] { announceUpdate(version, &stored) }
                _ = saveUpdateState(stored)
                pushData()
                return
            }
            updateError = message
            log("update failed: \(e)")
            pushData()
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = strings.t("alert_failed_title", lang)
            alert.informativeText = strings.t("alert_failed_body", lang, ["error": message])
            alert.runModal()
            return
        }
        if auto {
            stagedUpdate = staged
            if !isQuiet { log("update staged, waiting for a quiet moment") }
            maybeAutoUpdate()
        } else {
            swapAndRestart(staged, auto: false)
        }
    }

    func swapAndRestart(_ staged: URL, auto: Bool) {
        if auto {
            var stored = loadJSONObject(paths.updateState)
            stored["auto_swap"] = ["version": update?["version"] ?? "", "from": state.version, "url": update?["html_url"] ?? ""]
            _ = saveUpdateState(stored)
        }
        let target = Bundle.main.bundleURL
        log("update staged, replacing \(target.path) and restarting")
        do {
            try Self.launchSwap(staged: staged, target: target, pid: getpid(),
                                label: Bundle.main.bundleIdentifier ?? "", logFile: paths.log,
                                testFailFirstKickstart: isDev
                                    && CommandLine.arguments.contains("--update-test-fail-first-kickstart"))
        } catch {
            onUpdateStaged(nil, UpdateError("install", ["detail": "\(error)"], strings: strings), auto: auto)
            return
        }
        NSApp.terminate(nil)
    }

    // MARK: - Work off the main thread (updater.py)

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> (status: Int32, out: Data, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        guard (try? p.run()) != nil else { return (-1, Data(), "cannot start \(tool)") }
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, o, String(decoding: e, as: UTF8.self))
    }

    static func curl(_ url: URL, to out: URL? = nil, timeout: Int, strings: Strings) throws -> Data {
        var args = ["-fsSL", "--max-time", String(timeout),
                    "-H", "Accept: application/vnd.github+json", "-H", "User-Agent: ClaudeUsage-updater"]
        if let out { args += ["-o", out.path] }
        let r = run("/usr/bin/curl", args + [url.absoluteString])
        guard r.status == 0 else {
            let detail = r.err.trimmingCharacters(in: .whitespacesAndNewlines)
            throw UpdateError("download", ["detail": detail.isEmpty ? "\(r.status)" : detail], strings: strings)
        }
        return r.out
    }

    static func detach(_ mnt: URL) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: mnt.path, isDirectory: &isDir) else { return }
        if run("/usr/bin/hdiutil", ["detach", "-quiet", mnt.path]).status != 0 {
            run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mnt.path])
        }
    }

    /// Remove work dirs (and mounts) left behind by earlier failed updates.
    static func cleanupStale() {
        let tmp = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? []
        where name.hasPrefix(workPrefix) {
            let dir = tmp.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent("swap.sh").path) {
                continue   // a swap may still be running from this dir
            }
            detach(dir.appendingPathComponent("mnt"))
            try? FileManager.default.removeItem(at: dir)
        }
    }

    /// Download the release DMG, verify its signature and contents, and copy the
    /// new app to a private temp dir. Never touches the installed app.
    static func downloadAndStage(_ release: [String: String], current: String, bundleID: String,
                                 strings: Strings) throws -> URL {
        func fail(_ key: String, _ values: [String: Any] = [:]) -> UpdateError {
            UpdateError(key, values, strings: strings)
        }
        guard let dmgURL = release["dmg_url"].flatMap({ $0.isEmpty ? nil : URL(string: $0) }) else { throw fail("no_dmg") }
        guard let sigURL = release["sig_url"].flatMap({ $0.isEmpty ? nil : URL(string: $0) }) else { throw fail("unsigned") }
        let version = release["version"] ?? ""
        guard isNewer(version, than: current) else { throw fail("not_newer", ["new": version, "current": current]) }

        cleanupStale()
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent(workPrefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            let dmg = work.appendingPathComponent(dmgAsset)
            let sig = String(decoding: try curl(sigURL, timeout: 30, strings: strings), as: UTF8.self)
            try curl(dmgURL, to: dmg, timeout: 600, strings: strings)
            guard verifyReleaseSignature(try Data(contentsOf: dmg), sig) else { throw fail("sig_invalid") }

            let mnt = work.appendingPathComponent("mnt")
            try FileManager.default.createDirectory(at: mnt, withIntermediateDirectories: false)
            let appName = Bundle.main.bundleURL.lastPathComponent
            let staged = work.appendingPathComponent(appName)
            do {
                defer { detach(mnt) }   // never leave the DMG mounted
                guard run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen",
                                               "-mountpoint", mnt.path, dmg.path]).status == 0
                else { throw fail("dmg_open") }
                let src = mnt.appendingPathComponent(appName)
                guard FileManager.default.fileExists(atPath: src.path) else { throw fail("no_app", ["app": appName]) }
                guard run("/usr/bin/ditto", [src.path, staged.path]).status == 0 else { throw fail("copy") }
            }

            let info = NSDictionary(contentsOf: staged.appendingPathComponent("Contents/Info.plist")) ?? [:]
            guard info["CFBundleIdentifier"] as? String == bundleID else { throw fail("other_app") }
            let got = info["CFBundleShortVersionString"] as? String ?? ""
            // The signature covers the DMG, this pins it to the advertised version:
            // an old signed DMG can't be replayed as a "new" release (downgrade).
            guard parseVersion(got) == parseVersion(version) else {
                throw fail("version_mismatch", ["got": got, "expected": version])
            }
            guard run("/usr/bin/codesign", ["--verify", "--deep", staged.path]).status == 0 else {
                throw fail("codesign")
            }
            try? FileManager.default.removeItem(at: dmg)
            return staged
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw error
        }
    }

    // The swap script itself lives in UsageCore (`SwapScript.text`, tested).

    /// Start the swap script in its own session (so launchd doesn't kill it along
    /// with our LaunchAgent job); the caller must quit right after.
    static func launchSwap(staged: URL, target: URL, pid: pid_t, label: String, logFile: URL,
                           testFailFirstKickstart: Bool = false) throws {
        let script = staged.deletingLastPathComponent().appendingPathComponent("swap.sh")
        try SwapScript.text.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for fd: Int32 in 0...2 {
            posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0)
        }
        var argv = ["/bin/bash", script.path, String(pid), target.path, staged.path, label, logFile.path]
        // Dev-build test hook (taak 70): make the first kickstart fail.
        if testFailFirstKickstart { argv.append(SwapScript.failFirstKickstartArg) }
        var cargs = argv.map { strdup($0) } + [nil]
        defer { cargs.forEach { free($0) } }
        var child: pid_t = 0
        let rc = posix_spawn(&child, "/bin/bash", &actions, &attr, &cargs, environ)
        guard rc == 0 else { throw POSIXError(POSIXErrorCode(rawValue: rc) ?? .EIO) }
    }
}
