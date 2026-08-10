// rapidmlx-ctl.swift — rapid-mlx server watchdog menu bar
// buttons: ▶️ start | ⏸️ release prefix cache (keep latest turn) | ⏏️ stop
// bar spawns the server as a child process; dead process/health → auto-restart
// stopped: ▶️ enabled, ⏸️/⏏️ grey; running: ▶️ grey, ⏸️/⏏️ enabled
// build: swiftc -O -framework AppKit -o rapidmlx-ctl rapidmlx-ctl.swift
// deps: no plist — server is spawned/watched by this process

import AppKit
import Darwin

let BASE_URL = "http://127.0.0.1:8080"
let UID = getuid()
// bar runtime parallel to rapidmlx venv: ~/venv/rapidmlx-ctl/ (resolved at runtime)
let HOME_DIR = NSHomeDirectory()
let VENV_DIR = "\(HOME_DIR)/venv"
let RUNTIME_DIR = "\(VENV_DIR)/rapidmlx-ctl"
let CONFIG_PATH = "\(RUNTIME_DIR)/server-config.plist"
let PID_FILE = "\(RUNTIME_DIR)/rapidmlx-server.pid"
let MLX_LOG_DIR = "\(VENV_DIR)/rapidmlx/logs"

// MARK: - shell helpers
@discardableResult
func runShell(_ cmd: String) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = ["-c", cmd]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return (-1, "run error: \(error)") }
    p.waitUntilExit()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

// MARK: - server process management (bar owns lifecycle, no launchd plist)
func serverPID() -> Int32 {
    guard let s = try? String(contentsOfFile: PID_FILE, encoding: .utf8) else { return 0 }
    return Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
}

func processAlive(_ pid: Int32) -> Bool {
    guard pid > 0 else { return false }
    return kill(pid, 0) == 0
}

// process alive = in management (loading/running); health 200 = ready
func serverProcessAlive() -> Bool {
    return processAlive(serverPID())
}

func serverReady() -> Bool {
    let (_, out) = runShell("curl -s -m 3 -o /dev/null -w '%{http_code}' \(BASE_URL)/health")
    return out == "200"
}

func serverConfigDict() -> [String: Any]? {
    guard let data = FileManager.default.contents(atPath: CONFIG_PATH),
          let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
          let dict = plist as? [String: Any] else {
        return nil
    }
    return dict
}

func serverArgsFromConfig() -> [String]? {
    guard let dict = serverConfigDict(),
          let args = dict["ProgramArguments"] as? [String], !args.isEmpty else {
        return nil
    }
    return args
}

// log paths from config StandardOutPath/StandardErrorPath, fallback venv/rapidmlx/logs/
func logPath(_ key: String, _ fallback: String) -> String {
    if let dict = serverConfigDict(), let s = dict[key] as? String, !s.isEmpty {
        return s
    }
    return fallback
}

func startServer() -> Bool {
    guard let args = serverArgsFromConfig() else { return false }
    // clear leftovers → Process spawn → write PID
    _ = runShell("pkill -f 'rapid-mlx serve' 2>/dev/null; sleep 1")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: args[0])
    p.arguments = Array(args.dropFirst())
    let outPath = logPath("StandardOutPath", "\(MLX_LOG_DIR)/rapidmlx-out.log")
    let errPath = logPath("StandardErrorPath", "\(MLX_LOG_DIR)/rapidmlx-err.log")
    p.standardOutput = FileHandle(forWritingAtPath: outPath)
    p.standardError = FileHandle(forWritingAtPath: errPath)
    do {
        try p.run()
    } catch {
        return false
    }
    try? "\(p.processIdentifier)".write(toFile: PID_FILE, atomically: true, encoding: .utf8)
    return p.processIdentifier > 0
}

func stopServer() -> Bool {
    let pid = serverPID()
    if pid > 0 {
        _ = runShell("kill \(pid) 2>/dev/null")
        _ = runShell("kill -9 \(pid) 2>/dev/null")   // SIGKILL fallback
    }
    try? FileManager.default.removeItem(atPath: PID_FILE)
    return !serverProcessAlive()
}

func clearPrefixCache() -> Bool {
    // preferred: keep latest turn, evict rest of prefix cache (~90%) — needs Rapid-MLX patch
    let (_, out) = runShell("curl -s -m 10 -o /dev/null -w '%{http_code}' -X POST '\(BASE_URL)/v1/cache/retain?keep=1'")
    if out == "200" { return true }
    // fallback: stock upstream only has /v1/cache/clear (full clear) — works for everyone
    let (_, out2) = runShell("curl -s -m 10 -o /dev/null -w '%{http_code}' -X POST '\(BASE_URL)/v1/cache/clear'")
    return out2 == "200"
}

// MARK: - AppDelegate
final class AppDelegate: NSObject, NSApplicationDelegate {
    var labelItem: NSStatusItem!
    var startItem: NSStatusItem!
    var releaseItem: NSStatusItem!
    var stopItem: NSStatusItem!
    var infoItem: NSStatusItem!
    var lastError = ""
    var lastOp = ""
    var busy = false
    var wantRunning = false    // user-expected state: watchdog basis

    func makeItem(_ title: String, action: Selector?, enabled: Bool) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = title
        if let a = action {
            item.button?.action = a
            item.button?.target = self
        }
        item.button?.isEnabled = enabled
        return item
    }

    func refreshButtons() {
        let alive = serverProcessAlive()
        let ready = serverReady()
        startItem.button?.isEnabled = !alive && !busy
        releaseItem.button?.isEnabled = alive && !busy
        stopItem.button?.isEnabled = alive && !busy
        if busy {
            startItem.button?.title = "🔄"
            releaseItem.button?.title = "🔄"
            stopItem.button?.title = "🔄"
        } else {
            startItem.button?.title = "▶️"
            releaseItem.button?.title = "⏸️"
            stopItem.button?.title = "⏏️"
        }
        infoItem.button?.title = alive ? (ready ? "🟢" : "🟡") : "⚪"
        infoItem.menu = buildMenu()
    }

    // watchdog: expected running but dead → restart (health down but process alive = loading, no kill)
    func watchdogTick() {
        guard wantRunning, !busy else { return }
        if !serverProcessAlive() {
            busy = true
            refreshButtons()
            let ok = startServer()
            busy = false
            if ok {
                lastOp = "watchdog: detected abnormal exit, auto-restarted"
            } else {
                lastError = "watchdog restart failed"
                wantRunning = false
            }
            refreshButtons()
        }
    }

    // MARK: actions
    @objc func tapStart() {
        busy = true; refreshButtons()
        let ok = startServer()
        busy = false
        if ok {
            wantRunning = true
            lastOp = "starting, waiting for readiness…"
            lastError = ""
        } else {
            lastError = "start failed: spawn error"
            lastOp = ""
        }
        refreshButtons()
        // poll until ready (model load 30-90s)
        DispatchQueue.global().async {
            for _ in 0..<30 {
                sleep(3)
                if serverReady() { break }
            }
            DispatchQueue.main.async {
                if serverReady() {
                    self.lastOp = "server ready (127.0.0.1:8080)"
                } else if self.wantRunning {
                    self.lastError = "server not ready in 90s, logs: tail -20 \(MLX_LOG_DIR)/rapidmlx-err.log"
                }
                self.refreshButtons()
            }
        }
    }

    @objc func tapRelease() {
        busy = true; refreshButtons()
        let ok = clearPrefixCache()
        busy = false
        if ok {
            lastOp = "prefix cache released (kept latest turn)"
            lastError = ""
        } else {
            lastError = "cache release failed: /v1/cache/retain non-200"
            lastOp = ""
        }
        refreshButtons()
    }

    @objc func tapStop() {
        busy = true; refreshButtons()
        let ok = stopServer()
        busy = false
        wantRunning = false
        if ok {
            lastOp = "server stopped"
            lastError = ""
        } else {
            lastError = "stop failed: kill had no effect"
            lastOp = ""
        }
        refreshButtons()
    }

    // MARK: menu (info icon click)
    func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "rapid-mlx watchdog", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        let pid = serverPID()
        let alive = serverProcessAlive()
        let ready = serverReady()
        menu.addItem(NSMenuItem(title: "Server: \(alive ? (ready ? "running" : "loading") : "stopped") (PID \(pid > 0 ? "\(pid)" : "-"))", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Watchdog: \(wantRunning ? "ON (auto-restart)" : "OFF")", action: nil, keyEquivalent: ""))
        if !lastOp.isEmpty {
            menu.addItem(NSMenuItem(title: "✔ \(lastOp)", action: nil, keyEquivalent: ""))
        }
        if !lastError.isEmpty {
            menu.addItem(NSMenuItem(title: "⚠️ \(lastError)", action: nil, keyEquivalent: ""))
        }
        menu.addItem(NSMenuItem.separator())

        let forceStart = NSMenuItem(title: "Force Start", action: #selector(forceStart), keyEquivalent: "")
        forceStart.target = self
        menu.addItem(forceStart)
        let forceClear = NSMenuItem(title: "Force Release Cache", action: #selector(forceClear), keyEquivalent: "")
        forceClear.target = self
        menu.addItem(forceClear)
        let forceStop = NSMenuItem(title: "Force Quit (kill -9)", action: #selector(forceStop), keyEquivalent: "")
        forceStop.target = self
        menu.addItem(forceStop)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit Watcher", action: #selector(quitApp), keyEquivalent: "q"))
        return menu
    }

    @objc func forceStart() { wantRunning = true; _ = startServer(); refreshButtons() }
    @objc func forceClear() { _ = clearPrefixCache() }
    @objc func forceStop() { wantRunning = false; _ = stopServer(); refreshButtons() }
    @objc func quitApp() {
        // quitting watcher = stop server too (no orphans)
        wantRunning = false
        _ = stopServer()
        NSApplication.shared.terminate(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // macOS menu bar: later-created items go further left → RapidMLX: label must be created last
        startItem = makeItem("▶️", action: #selector(tapStart), enabled: true)
        releaseItem = makeItem("⏸️", action: #selector(tapRelease), enabled: false)
        stopItem = makeItem("⏏️", action: #selector(tapStop), enabled: false)
        infoItem = makeItem("⚪", action: nil, enabled: true)
        labelItem = makeItem("RapidMLX:", action: nil, enabled: true)
        // on launch, if server already running (after bar crash restart), resume watchdog
        if serverProcessAlive() {
            wantRunning = true
            lastOp = "attached to existing server, watchdog ON"
        }
        refreshButtons()
        Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.watchdogTick()
            self?.refreshButtons()
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
