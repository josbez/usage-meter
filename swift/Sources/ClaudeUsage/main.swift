import AppKit
import UsageCore

let args = CommandLine.arguments

// The numbers the popover shows, for Terminal and scripts (taak 84). Reads only
// the stored snapshots: no fetch, no Keychain, no second app instance.
//   ClaudeUsage --status [--json] [--source <id>]   (default: every visible source)
// Exit: 0 numbers, 1 no numbers, 2 only old numbers.
if args.count >= 2, args[1] == "--status" {
    var json = false, sourceId: String? = nil, i = 2
    while i < args.count {
        switch args[i] {
        case "--json": json = true
        case "--source" where i + 1 < args.count: sourceId = args[i + 1]; i += 1
        default:
            FileHandle.standardError.write(Data("usage: ClaudeUsage --status [--json] [--source <id>]\n".utf8))
            exit(64)
        }
        i += 1
    }
    guard let url = Bundle.main.url(forResource: "strings", withExtension: "json"),
          let strings = try? Strings(contentsOf: url) else {
        FileHandle.standardError.write(Data("strings.json missing from the bundle\n".utf8))
        exit(1)
    }
    let paths = Paths(isDev: Bundle.main.bundleIdentifier?.hasSuffix(".dev") ?? true)
    var files: [String: JSONObject] = [:]
    for file in (try? FileManager.default.contentsOfDirectory(at: paths.sourcesDir, includingPropertiesForKeys: nil)) ?? []
    where file.pathExtension == "json" {
        let id = file.deletingPathExtension().lastPathComponent
        if isValidSourceId(id) { files[id] = loadJSONObject(file) }
    }
    let settings = normalizeSettings(loadJSONObject(paths.settings))
    let now = Date()
    let found = statusSources(snapshotFiles: files, claudeCodeConfig: loadJSONObject(claudeCodeConfigFile()),
                              settings: settings, now: now)
    let sources = sourceId.map { id in found.available.filter { $0.source.id == id } } ?? found.visible
    let lang = languageFrom(Locale.preferredLanguages, defaultLang: strings.defaultLang)
    let report = UsageFormatter(strings: strings, now: now).statusReport(sources, settings: settings, lang: lang)
    if json, let data = try? JSONSerialization.data(withJSONObject: report.json,
                                                    options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
        print(String(decoding: data, as: UTF8.self))
    } else {
        print(report.text)
    }
    exit(report.exit.rawValue)
}

// Test hooks (no UI): render the notification thumbnail to a file.
//   ClaudeUsage --render-status-image <pct> <out.png>
if args.count == 4, args[1] == "--render-status-image", let pct = Int(args[2]) {
    do {
        try renderStatusImage(pct: pct).write(to: URL(fileURLWithPath: args[3]))
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(1)
    }
}

// Render the menu bar ring at 4x on a light or dark menu bar background:
//   ClaudeUsage --render-menubar-ring <pct> <light|dark> <out.png>
if args.count == 5, args[1] == "--render-menubar-ring", let pct = Int(args[2]) {
    let dark = args[3] == "dark"
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    let icon = menubarRingImage(menubarRing(sessionPct: pct), appearance: appearance)
    let scale: CGFloat = 4, side = 24 * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
    NSRect(x: 0, y: 0, width: side, height: side).fill()
    let r = NSRect(x: 4 * scale, y: 4 * scale, width: 16 * scale, height: 16 * scale)
    if icon.isTemplate {
        // What macOS does with a template image in the menu bar: tint with the label colour
        let tinted = NSImage(size: icon.size, flipped: false) { rect in
            icon.draw(in: rect)
            (dark ? NSColor.white : NSColor.black).set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: r)
    } else {
        icon.draw(in: r)
    }
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[4]))
    exit(0)
}

// Render the closed notch at 2x, black shape on a grey desktop (taak 88):
//   ClaudeUsage --render-notch <pct> <week pct> <timer or ""> <stress|mono> <out.png>
if args.count == 7, args[1] == "--render-notch", let pct = Int(args[2]), let week = Int(args[3]) {
    let content = NotchContent(sourceId: nil, fraction: Double(pct) / 100, face: nil, main: "\(pct)%", week: " / \(week)%",
                               timer: args[4], tone: .stress(pct), label: "")
    let d = NotchDrawing(content: content, mono: args[5] == "mono", devMark: "")
    let notchWidth: CGFloat = 200, h: CGFloat = 38, w = notchWidth + 2 * max(d.leftWidth, d.rightWidth)   // enough room in the menu bar
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w + 80) * 2, pixelsHigh: Int(h + 30) * 2, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: Int(w + 80), height: Int(h + 30))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(white: 0.45, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: w + 80, height: h + 30).fill()
    let strip = NSRect(x: 40, y: 30, width: w, height: h), r = CGFloat(NotchToken.radiusClosed)
    NSColor(NotchToken.bg).setFill()
    if let ctx = NSGraphicsContext.current?.cgContext {
        ctx.addPath(notchShape(body: strip, radius: r))
        ctx.fillPath()
    }
    d.draw(in: strip)
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[6]))
    exit(0)
}

// Check a release file against its .sig with the release key:
//   ClaudeUsage --verify-release <file> <file.sig>
if args.count == 4, args[1] == "--verify-release",
   let data = FileManager.default.contents(atPath: args[2]),
   let sig = try? String(contentsOfFile: args[3], encoding: .utf8) {
    let ok = verifyReleaseSignature(data, sig)
    print(ok ? "✓ handtekening geldig" : "✗ handtekening ongeldig")
    exit(ok ? 0 : 1)
}

// Sign a release file with the key in ~/.config/claude-usage (never in git):
//   ClaudeUsage --sign-release <file>   → <file>.sig
if args.count == 3, args[1] == "--sign-release" {
    let keyFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/claude-usage/release-signing-key.pem")
    guard let pem = try? String(contentsOf: keyFile, encoding: .utf8) else {
        print("✗ no signing key in \(keyFile.path)")
        exit(1)
    }
    guard let data = FileManager.default.contents(atPath: args[2]) else {
        print("✗ \(args[2]) not found")
        exit(1)
    }
    do {
        let sig = try signRelease(data, pem: pem)
        try (sig + "\n").write(toFile: args[2] + ".sig", atomically: true, encoding: .utf8)
        print("✓ \((args[2] as NSString).lastPathComponent).sig created and verified")
        exit(0)
    } catch {
        print("✗ \(error)")
        exit(1)
    }
}

// Probe (taak 48): does claude.ai answer a plain URLSession request with the
// sessionKey cookie, or does Cloudflare block it? Prints statuses and the key
// paths of the usage response (names and types only, no values).
//   ClaudeUsage --probe-native-fetch
if args.count == 2, args[1] == "--probe-native-fetch" {
    guard let key = try? claudeSessionKey(), !key.isEmpty else { print("no sessionKey"); exit(1) }
    let agents = ["default": nil,
                  "safari": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"]
    func get(_ path: String, _ ua: String?) -> (Int, String, Any?) {
        var req = URLRequest(url: URL(string: "https://claude.ai" + path)!, timeoutInterval: 20)
        req.setValue("sessionKey=\(key)", forHTTPHeaderField: "Cookie")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let ua { req.setValue(ua, forHTTPHeaderField: "User-Agent") }
        req.httpShouldHandleCookies = false
        let sem = DispatchSemaphore(value: 0)
        var out: (Int, String, Any?) = (0, "", nil)
        URLSession.shared.dataTask(with: req) { data, resp, err in
            let http = resp as? HTTPURLResponse
            let cf = http?.value(forHTTPHeaderField: "cf-mitigated") ?? ""
            out = (http?.statusCode ?? -1, cf.isEmpty ? (err.map { "\($0.localizedDescription)" } ?? "") : "cf-mitigated=\(cf)",
                   data.flatMap { try? JSONSerialization.jsonObject(with: $0) })
            sem.signal()
        }.resume()
        sem.wait()
        return out
    }
    func keyPaths(_ v: Any?, _ prefix: String = "") -> Set<String> {
        switch v {
        case let d as [String: Any]:
            return d.reduce(into: Set<String>()) { acc, kv in
                acc.formUnion(keyPaths(kv.value, prefix.isEmpty ? kv.key : "\(prefix).\(kv.key)"))
            }
        case let a as [Any]:
            return a.isEmpty ? ["\(prefix)[] (leeg)"] : a.reduce(into: Set<String>()) { $0.formUnion(keyPaths($1, "\(prefix)[]")) }
        case is NSNull: return ["\(prefix): null"]
        case is String: return ["\(prefix): string"]
        case let n as NSNumber: return ["\(prefix): \(CFGetTypeID(n) == CFBooleanGetTypeID() ? "bool" : "number")"]
        default: return ["\(prefix): ?"]
        }
    }
    var usageShape = Set<String>()
    for (name, ua) in agents.sorted(by: { $0.key < $1.key }) {
        let (st, note, json) = get("/api/bootstrap", ua)
        print("[\(name)] bootstrap: HTTP \(st) json=\(json != nil) \(note)")
        let orgs = (((json as? [String: Any])?["account"] as? [String: Any])?["memberships"] as? [[String: Any]] ?? [])
            .compactMap { ($0["organization"] as? [String: Any])?["uuid"] as? String }
        for (i, org) in orgs.enumerated() {
            let (st, note, json) = get("/api/organizations/\(org)/usage?cedar_ember=1", ua)
            let has = (json as? [String: Any])?["five_hour"] != nil
            print("[\(name)]   org \(i + 1) usage: HTTP \(st) five_hour=\(has) \(note)")
            if name == "default", has {
                usageShape.formUnion(keyPaths(json))
                // limits[]: only the server's own labels and percentages, no account data
                for l in (json as? [String: Any])?["limits"] as? [[String: Any]] ?? [] {
                    print("    limits: kind=\(l["kind"] ?? "-") group=\(l["group"] ?? "-") "
                          + "severity=\(l["severity"] ?? "-") percent=\(l["percent"] ?? "-") active=\(l["is_active"] ?? "-")")
                }
            }
        }
    }
    // Raised limits ("2x"): only this one feature config, plus where it was found
    let (_, _, boot) = get("/api/bootstrap", nil)
    let orgIds = (((boot as? [String: Any])?["account"] as? [String: Any])?["memberships"] as? [[String: Any]] ?? [])
        .compactMap { ($0["organization"] as? [String: Any])?["uuid"] as? String }
    print("bootstrap keys: \((boot as? [String: Any] ?? [:]).keys.sorted().joined(separator: " "))")
    for (i, org) in orgIds.enumerated() {
        let (st, note, json) = get(raisedLimitsPath(org: org), nil)
        let root = json as? [String: Any] ?? [:]
        print("org \(i + 1) app_start: HTTP \(st) \(note) keys: \(root.keys.sorted().joined(separator: " "))")
        for part in ["growthbook", "org_growthbook"] {
            let features = (root[part] as? [String: Any])?["features"] as? [String: Any] ?? [:]
            print("  \(part): \(features.count) features; raised limits: \(features[featureKey(raisedLimitsFeature)] ?? features[raisedLimitsFeature] ?? "absent")")
        }
    }
    // Key paths and value types of the usage response, never the values themselves
    print("usage-sleutels:")
    usageShape.sorted().forEach { print("  \($0)") }
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
let delegate = AppDelegate()
// --test-notification: post one sample limit notification after launch.
delegate.postTestNotification = args.contains("--test-notification")
app.delegate = delegate
app.run()
