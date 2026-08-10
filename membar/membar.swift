// membar.swift — menu bar memory monitor: pressure + swap + business aggregation
// build: swiftc -O -framework AppKit -o membar membar.swift
// run: ./membar  (LaunchAgent recommended)
import AppKit
import Darwin

// ---------- runtime config (no hardcoded paths, parallel to rapidmlx venv: ~/venv/membar-ctl/) ----------
let HOME_DIR = NSHomeDirectory()
let RUNTIME_DIR = "\(HOME_DIR)/venv/membar-ctl"
let CONFIG_PATH = "\(RUNTIME_DIR)/membar-config.plist"
let DEFAULT_METRICS_URL = "http://127.0.0.1:8080/metrics"
let DEFAULT_INTERVAL = 3.0

func configValue(_ key: String) -> Any? {
    guard let data = FileManager.default.contents(atPath: CONFIG_PATH),
          let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
          let dict = plist as? [String: Any] else { return nil }
    return dict[key]
}

// ---------- business classification rules ----------
func classify(_ cmd: String) -> String {
    let rules: [(String, String)] = [
        ("hermes_cli.main gateway", "Hermes Gateway"),
        ("api-key-vault", "API Key Vault"),
        ("rapid-mlx", "Rapid-MLX"),
        ("hermes-vipd", "VIP daemon"),
        ("colima", "colima VM"),
        ("limactl", "colima (lima)"),
        ("tincd", "tinc VPN"),
        ("Hermes.app", "Hermes Desktop"),
        ("nousresearch.hermes", "Hermes Desktop"),
        ("Mos.app", "Mos"),
        ("WeChat", "WeChat"),
        ("xinWeChat", "WeChat"),
        ("wxocr", "WeChat OCR"),
        ("wxplayer", "WeChat Player"),
        ("firefox", "Firefox"),
        ("Doubao", "Doubao"),
        ("doubao", "Doubao"),
        ("ssh-agent", "SSH agent"),
        ("watchdogd", "System watchdog"),
        // system processes
        ("/System/", "System"),
        ("/usr/libexec/", "System"),
        ("/usr/sbin/", "System"),
        ("/sbin/", "System"),
        ("/usr/bin/", "System"),
        ("kernel_task", "System kernel"),
        ("WindowServer", "System GUI"),
        ("Dock", "System GUI"),
        ("Finder", "System GUI"),
        ("ControlCenter", "System GUI"),
        ("NotificationCenter", "System GUI"),
        ("SystemUIServer", "System GUI"),
        ("launchd", "System"),
        ("configd", "System"),
        ("mds_stores", "System Spotlight"),
        ("backupd", "System"),
        ("symptomsd", "System"),
        ("rapportd", "System"),
        ("hidd", "System"),
        ("coreaudiod", "System audio"),
        ("loginwindow", "System GUI"),
    ]
    for (pattern, label) in rules where cmd.contains(pattern) {
        return label
    }
    if cmd.contains("python") { return "Other python" }
    if cmd.contains("bash") { return "Other bash" }
    return "Other"
}

// ---------- read pressure + swap ----------
struct MemInfo {
    var usedMB: Double = 0
    var totalMB: Double = 0
    var swapUsedMB: Double = 0
    var swapTotalMB: Double = 0
    var pressure: Int = 0
    var freePct: Int = -1   // kern.memorystatus_level: free memory pct (0-100), -1=read failed
}

func readMemInfo() -> MemInfo {
    var info = MemInfo()
    var stats = vm_statistics64()
    var count = UInt32(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    if kr == KERN_SUCCESS {
        var basic = host_basic_info()
        var bcount = UInt32(MemoryLayout<host_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &basic) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(bcount)) {
                host_info(mach_host_self(), HOST_BASIC_INFO, $0, &bcount)
            }
        }
        let page = Double(vm_page_size)
        let active = Double(stats.active_count) * page
        let inactive = Double(stats.inactive_count) * page
        let speculative = Double(stats.speculative_count) * page
        let wired = Double(stats.wire_count) * page
        let compressed = Double(stats.compressor_page_count) * page
        let purgeable = Double(stats.purgeable_count) * page
        let external = Double(stats.external_page_count) * page
        info.totalMB = Double(basic.max_mem) / 1048576
        info.usedMB = (active + inactive + speculative + wired + compressed - purgeable - external) / 1048576
    }
    var intSize = MemoryLayout<UInt32>.size
    var level: UInt32 = 0
    sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &intSize, nil, 0)
    info.pressure = Int(level)
    var freePct: Int32 = -1
    var fpSize = MemoryLayout<Int32>.size
    if sysctlbyname("kern.memorystatus_level", &freePct, &fpSize, nil, 0) == 0 {
        info.freePct = Int(freePct)
    }
    var swap = xsw_usage()
    var sSize = MemoryLayout<xsw_usage>.size
    sysctlbyname("vm.swapusage", &swap, &sSize, nil, 0)
    info.swapUsedMB = Double(swap.xsu_used) / 1048576
    info.swapTotalMB = Double(swap.xsu_total) / 1048576
    return info
}

// ---------- read processes + business aggregation (parent-aware) ----------
struct ProcEntry {
    let pid: String
    let ppid: String
    let rssMB: Double
    let cmd: String
}

func readProcesses() -> [ProcEntry] {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/ps")
    task.arguments = ["-axo", "pid=,ppid=,rss=,command="]
    let pipe = Pipe()
    task.standardOutput = pipe
    try? task.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    let text = String(data: data, encoding: .utf8) ?? ""
    var entries: [ProcEntry] = []
    for line in text.split(separator: "\n") {
        let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        guard parts.count >= 4, let rss = Double(parts[2]) else { continue }
        let cmd = String(parts[3])
        if cmd.contains("membar") || cmd.contains("grep") { continue }
        entries.append(ProcEntry(pid: String(parts[0]), ppid: String(parts[1]), rssMB: rss / 1024.0, cmd: cmd))
    }
    return entries
}

func readMetalInferenceMB() -> Double {
    // GPU inference/weights: read rapid-mlx /metrics: rapid_mlx_metal_active_memory_bytes
    // Metal memory (weights+KV cache) is NOT in process RSS; read separately
    // source is rapid-mlx (8080); extendable to other inference services
    let url = configValue("MetricsURL") as? String ?? DEFAULT_METRICS_URL
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    task.arguments = ["-s", "-m", "2", url]
    let pipe = Pipe()
    task.standardOutput = pipe
    task.standardError = Pipe()
    try? task.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    let text = String(data: data, encoding: .utf8) ?? ""
    for line in text.split(separator: "\n") {
        if line.hasPrefix("rapid_mlx_metal_active_memory_bytes") {
            let parts = line.split(separator: " ")
            if parts.count >= 2, let v = Double(parts[1]) {
                return v / 1048576.0
            }
        }
    }
    return 0
}

func parentClassified(_ p: ProcEntry, by cmdByPid: [String: String]) -> String? {
    guard let parentCmd = cmdByPid[p.ppid] else { return nil }
    let parentBiz = classify(parentCmd)
    if parentBiz.hasPrefix("Other") || parentBiz == "Other" { return nil }
    return parentBiz
}

func readBusiness() -> ([(String, Double, Int)], [(String, Double, String)]) {
    let procs = readProcesses()
    var cmdByPid: [String: String] = [:]
    for p in procs { cmdByPid[p.pid] = p.cmd }
    var agg: [String: (Double, Int)] = [:]
    var unknownDetail: [(String, Double, String)] = []
    for p in procs {
        var biz = classify(p.cmd)
        if biz.hasPrefix("Other") || biz == "Other" {
            if let parentBiz = parentClassified(p, by: cmdByPid) {
                biz = parentBiz
            } else {
                unknownDetail.append((p.cmd, p.rssMB, p.pid))
            }
        }
        if agg[biz] != nil { agg[biz]!.0 += p.rssMB; agg[biz]!.1 += 1 } else { agg[biz] = (p.rssMB, 1) }
    }
    // GPU inference/weights as its own category (generic, not tied to a business)
    let metalMB = readMetalInferenceMB()
    if metalMB > 0 { agg["GPU inference"] = (metalMB, 1) }
    let sorted = agg.map { ($0.key, $0.value.0, $0.value.1) }.sorted { $0.1 > $1.1 }
    unknownDetail.sort { $0.1 > $1.1 }
    return (sorted, unknownDetail)
}

// ---------- menu bar ----------
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

func pressureText(_ level: Int) -> String {
    // kern.memorystatus_vm_pressure_level returns a dispatch bitmask:
    // 1(normal) / 2(warn) / 4(critical) — see XNU kern_memorystatus_notify.c
    switch level { case 2: return "⚠️"; case 4: return "🔴"; default: return "" }
}

// pressure pct = 100 - free pct (same source as memory_pressure: kern.memorystatus_level)
func pressurePctText(_ freePct: Int) -> String {
    let pct = 100 - freePct
    switch pct {
    case 85...: return "🔴"      // red: heavy swap, system sluggish
    case 60..<85: return "🟡"    // yellow: heavy compression, swap imminent
    default: return "🟢"         // green: plenty of memory
    }
}

func update() {
    let mem = readMemInfo()
    let usedPct = mem.totalMB > 0 ? Int(mem.usedMB / mem.totalMB * 100) : 0
    let swapText = mem.swapUsedMB > 0.5 ? String(format: " swap%.1fG", mem.swapUsedMB / 1024) : ""
    var title: String
    if mem.freePct >= 0 {
        let pct = 100 - mem.freePct
        title = "Mem: \(pressurePctText(mem.freePct)) \(pct)%"
    } else {
        title = "Mem: \(pressureText(mem.pressure))"
    }
    title += swapText
    statusItem.button?.title = title

    let menu = NSMenu()
    menu.addItem(NSMenuItem(title: String(format: "Memory: %.1fG / %.1fG (%d%%)", mem.usedMB / 1024, mem.totalMB / 1024, usedPct), action: nil, keyEquivalent: ""))
    let pressureName: String
    switch mem.pressure { case 2: pressureName = "warning"; case 4: pressureName = "critical"; default: pressureName = "normal" }
    if mem.freePct >= 0 {
        menu.addItem(NSMenuItem(title: String(format: "Pressure: %d%% (%@)", 100 - mem.freePct, pressureName), action: nil, keyEquivalent: ""))
    } else {
        menu.addItem(NSMenuItem(title: "Pressure: \(pressureName)", action: nil, keyEquivalent: ""))
    }
    menu.addItem(NSMenuItem(title: String(format: "Swap: %.2fG / %.2fG", mem.swapUsedMB / 1024, mem.swapTotalMB / 1024), action: nil, keyEquivalent: ""))
    menu.addItem(NSMenuItem.separator())

    let (top, unknownDetail) = readBusiness()
    for (biz, mb, count) in top {
        let padded = biz.padding(toLength: 16, withPad: " ", startingAt: 0)
        let title = "\(padded) \(String(format: "%6.1f", mb)) MB  (\(count))"
        if biz == "Other" && !unknownDetail.isEmpty {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let shown = unknownDetail.prefix(12)
            for (cmd, mb2, pid) in shown {
                let short = cmd.count > 70 ? String(cmd.prefix(70)) + "…" : cmd
                let pidPad = pid.padding(toLength: 7, withPad: " ", startingAt: 0)
                let mbText = String(format: "%7.1f", mb2)
                sub.addItem(NSMenuItem(title: "\(pidPad) \(mbText) MB  \(short)", action: nil, keyEquivalent: ""))
            }
            if unknownDetail.count > 12 {
                sub.addItem(NSMenuItem(title: "...and \(unknownDetail.count - 12) more", action: nil, keyEquivalent: ""))
            }
            item.submenu = sub
            menu.addItem(item)
        } else {
            menu.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
        }
    }
    menu.addItem(NSMenuItem.separator())
    menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    statusItem.menu = menu
}

update()
let interval = (configValue("Interval") as? Double) ?? DEFAULT_INTERVAL
Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in update() }
app.run()
