// membar.swift — 菜单栏内存监控:压力+swap+业务聚合
// 编译: swiftc -O -framework AppKit -o membar membar.swift
// 运行: ./membar  (建议 LaunchAgent 自启)
import AppKit
import Darwin

// ---------- runtime 配置 (不硬编码, 与 rapidmlx venv 平行: ~/venv/membar-ctl/) ----------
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

// ---------- 业务分类规则 ----------
func classify(_ cmd: String) -> String {
    let rules: [(String, String)] = [
        ("hermes_cli.main gateway", "Hermes Gateway"),
        ("api-key-vault", "API Key Vault"),
        ("rapid-mlx", "Rapid-MLX"),
        ("hermes-vipd", "VIP daemon"),
        ("colima", "colima容器"),
        ("limactl", "colima(lima)"),
        ("tincd", "tinc VPN"),
        ("Hermes.app", "Hermes桌面"),
        ("nousresearch.hermes", "Hermes桌面"),
        ("Mos.app", "Mos鼠标"),
        ("WeChat", "微信"),
        ("xinWeChat", "微信"),
        ("wxocr", "微信OCR"),
        ("wxplayer", "微信播放"),
        ("firefox", "Firefox"),
        ("Doubao", "豆包"),
        ("doubao", "豆包"),
        ("ssh-agent", "SSH agent"),
        ("watchdogd", "系统看门狗(内核/用户卡死→重启)"),
        // 系统进程
        ("/System/", "系统"),
        ("/usr/libexec/", "系统"),
        ("/usr/sbin/", "系统"),
        ("/sbin/", "系统"),
        ("/usr/bin/", "系统"),
        ("kernel_task", "系统内核"),
        ("WindowServer", "系统GUI"),
        ("Dock", "系统GUI"),
        ("Finder", "系统GUI"),
        ("ControlCenter", "系统GUI"),
        ("NotificationCenter", "系统GUI"),
        ("SystemUIServer", "系统GUI"),
        ("launchd", "系统"),
        ("configd", "系统"),
        ("mds_stores", "系统Spotlight"),
        ("backupd", "系统"),
        ("symptomsd", "系统"),
        ("rapportd", "系统"),
        ("hidd", "系统"),
        ("coreaudiod", "系统音频"),
        ("loginwindow", "系统GUI"),
    ]
    for (pattern, label) in rules where cmd.contains(pattern) {
        return label
    }
    if cmd.contains("python") { return "其他python" }
    if cmd.contains("bash") { return "其他bash" }
    return "其他"
}

// ---------- 读取压力 + swap ----------
struct MemInfo {
    var usedMB: Double = 0
    var totalMB: Double = 0
    var swapUsedMB: Double = 0
    var swapTotalMB: Double = 0
    var pressure: Int = 0
    var freePct: Int = -1   // kern.memorystatus_level: 系统内存空闲百分比(0-100), -1=读取失败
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

// ---------- 读取进程 + 业务聚合 (含父进程归类) ----------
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
    // GPU 推理/权重占用: 读 rapid-mlx 的 /metrics: rapid_mlx_metal_active_memory_bytes
    // Metal 内存(权重+KV cache)不计入进程 RSS, 需要单独取
    // 数据源当前为 rapid-mlx(8080), 未来可扩展其他推理服务的指标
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
    if parentBiz.hasPrefix("其他") || parentBiz == "其他" { return nil }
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
        if biz.hasPrefix("其他") || biz == "其他" {
            if let parentBiz = parentClassified(p, by: cmdByPid) {
                biz = parentBiz
            } else {
                unknownDetail.append((p.cmd, p.rssMB, p.pid))
            }
        }
        if agg[biz] != nil { agg[biz]!.0 += p.rssMB; agg[biz]!.1 += 1 } else { agg[biz] = (p.rssMB, 1) }
    }
    // GPU 推理/权重占用独立成类(不挂具体业务, 通用)
    let metalMB = readMetalInferenceMB()
    if metalMB > 0 { agg["GPU推理"] = (metalMB, 1) }
    let sorted = agg.map { ($0.key, $0.value.0, $0.value.1) }.sorted { $0.1 > $1.1 }
    unknownDetail.sort { $0.1 > $1.1 }
    return (sorted, unknownDetail)
}

// ---------- 菜单栏 ----------
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

func pressureText(_ level: Int) -> String {
    // kern.memorystatus_vm_pressure_level 返回 dispatch 位掩码:
    // 1(normal) / 2(warn) / 4(critical) — 见 XNU kern_memorystatus_notify.c
    switch level { case 2: return "⚠️"; case 4: return "🔴"; default: return "" }
}

// 压力百分比 = 100 - 系统内存空闲百分比 (与 memory_pressure 命令同源, kern.memorystatus_level)
func pressurePctText(_ freePct: Int) -> String {
    let pct = 100 - freePct
    switch pct {
    case 85...: return "🔴"      // 红色: 频繁 swap, 系统易卡
    case 60..<85: return "🟡"    // 黄色: 大量压缩, 准备 swap
    default: return "🟢"         // 绿色: 内存充足
    }
}

func update() {
    let mem = readMemInfo()
    let usedPct = mem.totalMB > 0 ? Int(mem.usedMB / mem.totalMB * 100) : 0
    let swapText = mem.swapUsedMB > 0.5 ? String(format: " swap%.1fG", mem.swapUsedMB / 1024) : ""
    var title: String
    if mem.freePct >= 0 {
        let pct = 100 - mem.freePct
        title = "内存：\(pressurePctText(mem.freePct))压力 \(pct)%"
    } else {
        title = "内存：\(pressureText(mem.pressure))压力"
    }
    title += swapText
    statusItem.button?.title = title

    let menu = NSMenu()
    menu.addItem(NSMenuItem(title: String(format: "内存: %.1fG / %.1fG (%d%%)", mem.usedMB / 1024, mem.totalMB / 1024, usedPct), action: nil, keyEquivalent: ""))
    let pressureName: String
    switch mem.pressure { case 2: pressureName = "warning"; case 4: pressureName = "critical"; default: pressureName = "normal" }
    if mem.freePct >= 0 {
        menu.addItem(NSMenuItem(title: String(format: "压力: %d%% (%@)", 100 - mem.freePct, pressureName), action: nil, keyEquivalent: ""))
    } else {
        menu.addItem(NSMenuItem(title: "压力: \(pressureName)", action: nil, keyEquivalent: ""))
    }
    menu.addItem(NSMenuItem(title: String(format: "Swap: %.2fG / %.2fG", mem.swapUsedMB / 1024, mem.swapTotalMB / 1024), action: nil, keyEquivalent: ""))
    menu.addItem(NSMenuItem.separator())

    let (top, unknownDetail) = readBusiness()
    for (biz, mb, count) in top {
        let padded = biz.padding(toLength: 16, withPad: " ", startingAt: 0)
        let title = "\(padded) \(String(format: "%6.1f", mb)) MB  (\(count))"
        if biz == "其他" && !unknownDetail.isEmpty {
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
                sub.addItem(NSMenuItem(title: "...还有 \(unknownDetail.count - 12) 个", action: nil, keyEquivalent: ""))
            }
            item.submenu = sub
            menu.addItem(item)
        } else {
            menu.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
        }
    }
    menu.addItem(NSMenuItem.separator())
    menu.addItem(NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    statusItem.menu = menu
}

update()
let interval = (configValue("Interval") as? Double) ?? DEFAULT_INTERVAL
Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in update() }
app.run()
