import Foundation

/// The detached script that swaps the app bundle after the app quit and restarts
/// it (taak 70). Pure text so it can be tested; `Updater.swift` writes and spawns it.
///
/// Arguments: PID TARGET NEW LABEL LOG [test-fail-first-kickstart].
/// The script outlives the app, so nothing in it may block forever: every wait
/// has a deadline and every external restart command runs under a watchdog.
public enum SwapScript {
    /// Dev-build test hook: makes the first `launchctl kickstart` use a label that
    /// does not exist, so the retry and `open` fallback can be exercised.
    public static let failFirstKickstartArg = "test-fail-first-kickstart"

    public static let text = #"""
    #!/bin/bash
    PID="$1"; TARGET="$2"; NEW="$3"; LABEL="$4"; LOG="$5"; HOOK="$6"
    log() { echo "$(date '+%Y-%m-%d %H:%M:%S') update: $*" >> "$LOG"; }
    # run_limited SECONDS CMD...: run CMD, kill it after SECONDS (never hang).
    run_limited() {
        local secs="$1"; shift
        "$@" >/dev/null 2>&1 &
        local p=$! i
        for ((i = 0; i < secs * 2; i++)); do kill -0 "$p" 2>/dev/null || break; sleep 0.5; done
        if kill -0 "$p" 2>/dev/null; then kill -9 "$p" 2>/dev/null; log "restart command timed out: $1"; fi
        wait "$p" 2>/dev/null
    }
    # running: the job has a pid (launchctl) or the app binary is running from TARGET.
    running() {
        /bin/launchctl print "gui/$(id -u)/$LABEL" 2>/dev/null | grep -Eq '^[[:space:]]*pid = [0-9]+' && return 0
        /usr/bin/pgrep -f "$TARGET/Contents/MacOS/" >/dev/null 2>&1
    }
    # wait_running: up to ~10 s.
    wait_running() {
        local i
        for ((i = 0; i < 20; i++)); do running && return 0; sleep 0.5; done
        return 1
    }
    for _ in $(seq 1 60); do kill -0 "$PID" 2>/dev/null || break; sleep 0.5; done
    BACKUP="$TARGET.previous"
    rm -rf "$BACKUP"
    if ! mv "$TARGET" "$BACKUP"; then
        # Nothing moved (no permission): the old app is still in place, leave it alone
        log "replace failed, old version kept"
    elif /usr/bin/ditto "$NEW" "$TARGET"; then
        /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null
        rm -rf "$BACKUP"
        log "new version installed"
        # The old widget extension keeps running and fails every reload ("Bundle version
        # did not match", taak 83a): stop it, macOS starts the new one when needed.
        /usr/bin/pkill -f "$TARGET/Contents/PlugIns/UsageMeterWidget.appex/" 2>/dev/null
    else
        rm -rf "$TARGET"
        mv "$BACKUP" "$TARGET"
        log "replace failed, old version restored"
    fi
    if /bin/launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
        FIRST="$LABEL"
        [ "$HOOK" = "\#(failFirstKickstartArg)" ] && FIRST="$LABEL.test-missing" && log "test hook: first kickstart uses a missing label"
        run_limited 10 /bin/launchctl kickstart -k "gui/$(id -u)/$FIRST"
        if wait_running; then
            log "restarted via launchctl"
        else
            log "restart retried (app not running after 10 s)"
            run_limited 10 /bin/launchctl kickstart -k "gui/$(id -u)/$LABEL"
            if wait_running; then
                log "restarted via launchctl after retry"
            else
                log "restart via open (launchctl did not start the app)"
                run_limited 10 /usr/bin/open "$TARGET"
                if wait_running; then log "restarted via open"; else log "restart failed, app not running"; fi
            fi
        fi
    else
        run_limited 10 /usr/bin/open "$TARGET"
        log "restarted via open (no LaunchAgent)"
    fi
    rm -rf "$(dirname "$NEW")"
    """#
}
