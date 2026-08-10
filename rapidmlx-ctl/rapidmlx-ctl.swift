// rapidmlx-ctl.swift — rapid-mlx 服务看护工具条
// 三按钮排一行: ▶️ 启动 | ⏸️ 释放prefix cache(保留最近1回合) | ⏏️ 退出
// bar 直接 spawn server 子进程并看护: 进程死/health挂 → 自动拉起
// 服务未运行: ▶️ 可用, ⏸️/⏏️ 灰色; 服务运行中: ▶️ 灰色, ⏸️/⏏️ 可用
// 编译: swiftc -O -framework AppKit -o rapidmlx-ctl rapidmlx-ctl.swift
// 依赖: 无 plist 依赖 — server 由本进程 spawn/看护

import AppKit
import Darwin

let BASE_URL = "http://127.0.0.1:8080"
let UID = getuid()
// bar runtime 与 rapidmlx venv 平行: ~/venv/rapidmlx-ctl/ (用户无关, 运行时解析)
let HOME_DIR = NSHomeDirectory()
let VENV_DIR = "\(HOME_DIR)/venv"
let RUNTIME_DIR = "\(VENV_DIR)/rapidmlx-ctl"
let CONFIG_PATH = "\(RUNTIME_DIR)/server-config.plist"
let PID_FILE = "\(RUNTIME_DIR)/rapidmlx-server.pid"
let MLX_LOG_DIR = "\(VENV_DIR)/rapidmlx/logs"

// MARK: - shell 执行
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

// MARK: - server 进程管理 (bar 直接看护, 无 launchd plist)
func serverPID() -> Int32 {
    guard let s = try? String(contentsOfFile: PID_FILE, encoding: .utf8) else { return 0 }
    return Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
}

func processAlive(_ pid: Int32) -> Bool {
    guard pid > 0 else { return false }
    return kill(pid, 0) == 0
}

// 进程存活 = 服务在管 (加载中/运行中); health 200 = 就绪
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

// 日志路径从配置 StandardOutPath/StandardErrorPath 读, 缺省回退 venv/rapidmlx/logs/
func logPath(_ key: String, _ fallback: String) -> String {
    if let dict = serverConfigDict(), let s = dict[key] as? String, !s.isEmpty {
        return s
    }
    return fallback
}

func startServer() -> Bool {
    guard let args = serverArgsFromConfig() else { return false }
    // 清残留 → Process spawn → 记 PID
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
        _ = runShell("kill -9 \(pid) 2>/dev/null")   // SIGKILL 兜底
    }
    try? FileManager.default.removeItem(atPath: PID_FILE)
    return !serverProcessAlive()
}

func clearPrefixCache() -> Bool {
    // 优先: 保留最近 1 回合, 释放其余 prefix cache (~90%) — 需要 Rapid-MLX patch
    let (_, out) = runShell("curl -s -m 10 -o /dev/null -w '%{http_code}' -X POST '\(BASE_URL)/v1/cache/retain?keep=1'")
    if out == "200" { return true }
    // 降级: 上游原版只有 /v1/cache/clear (清空全部) — 保证社区用户可用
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
    var wantRunning = false    // 用户期望状态: 看护依据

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

    // 看护: 期望 running 但进程死了 → 自动拉起 (health 挂但进程活 = 加载中, 不误杀)
    func watchdogTick() {
        guard wantRunning, !busy else { return }
        if !serverProcessAlive() {
            busy = true
            refreshButtons()
            let ok = startServer()
            busy = false
            if ok {
                lastOp = "看护: 检测到服务异常, 已自动拉起"
            } else {
                lastError = "看护重启失败"
                wantRunning = false
            }
            refreshButtons()
        }
    }

    // MARK: 动作
    @objc func tapStart() {
        busy = true; refreshButtons()
        let ok = startServer()
        busy = false
        if ok {
            wantRunning = true
            lastOp = "启动中, 等待就绪…"
            lastError = ""
        } else {
            lastError = "启动失败: spawn 错误"
            lastOp = ""
        }
        refreshButtons()
        // 轮询等待就绪 (模型加载 30-90s)
        DispatchQueue.global().async {
            for _ in 0..<30 {
                sleep(3)
                if serverReady() { break }
            }
            DispatchQueue.main.async {
                if serverReady() {
                    self.lastOp = "服务已就绪 (127.0.0.1:8080)"
                } else if self.wantRunning {
                    self.lastError = "服务未在 90s 内就绪, 查日志: tail -20 \(MLX_LOG_DIR)/rapidmlx-err.log"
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
            lastOp = "已释放 prefix cache (保留最近1回合)"
            lastError = ""
        } else {
            lastError = "释放缓存失败: /v1/cache/retain 非200"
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
            lastOp = "服务已停止"
            lastError = ""
        } else {
            lastError = "退出失败: kill 未生效"
            lastOp = ""
        }
        refreshButtons()
    }

    // MARK: 菜单 (信息图标点击)
    func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "rapid-mlx 看护", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        let pid = serverPID()
        let alive = serverProcessAlive()
        let ready = serverReady()
        menu.addItem(NSMenuItem(title: "服务: \(alive ? (ready ? "运行中" : "加载中") : "未运行") (PID \(pid > 0 ? "\(pid)" : "-"))", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "看护: \(wantRunning ? "开 (异常自动拉起)" : "关")", action: nil, keyEquivalent: ""))
        if !lastOp.isEmpty {
            menu.addItem(NSMenuItem(title: "✔ \(lastOp)", action: nil, keyEquivalent: ""))
        }
        if !lastError.isEmpty {
            menu.addItem(NSMenuItem(title: "⚠️ \(lastError)", action: nil, keyEquivalent: ""))
        }
        menu.addItem(NSMenuItem.separator())

        let forceStart = NSMenuItem(title: "强制启动", action: #selector(forceStart), keyEquivalent: "")
        forceStart.target = self
        menu.addItem(forceStart)
        let forceClear = NSMenuItem(title: "强制释放缓存", action: #selector(forceClear), keyEquivalent: "")
        forceClear.target = self
        menu.addItem(forceClear)
        let forceStop = NSMenuItem(title: "强制退出 (kill -9)", action: #selector(forceStop), keyEquivalent: "")
        forceStop.target = self
        menu.addItem(forceStop)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "退出看护", action: #selector(quitApp), keyEquivalent: "q"))
        return menu
    }

    @objc func forceStart() { wantRunning = true; _ = startServer(); refreshButtons() }
    @objc func forceClear() { _ = clearPrefixCache() }
    @objc func forceStop() { wantRunning = false; _ = stopServer(); refreshButtons() }
    @objc func quitApp() {
        // 退出看护 = 同时停 server (看护者离开, 不留孤儿)
        wantRunning = false
        _ = stopServer()
        NSApplication.shared.terminate(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // macOS 菜单栏: 越晚创建的 item 越靠左 → RapidMLX： 标签必须最后创建才在最左边
        startItem = makeItem("▶️", action: #selector(tapStart), enabled: true)
        releaseItem = makeItem("⏸️", action: #selector(tapRelease), enabled: false)
        stopItem = makeItem("⏏️", action: #selector(tapStop), enabled: false)
        infoItem = makeItem("⚪", action: nil, enabled: true)
        labelItem = makeItem("RapidMLX：", action: nil, enabled: true)
        // 启动时若 server 已在跑 (bar 崩溃重启后接管), 恢复看护
        if serverProcessAlive() {
            wantRunning = true
            lastOp = "接管已有服务, 看护已开"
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
