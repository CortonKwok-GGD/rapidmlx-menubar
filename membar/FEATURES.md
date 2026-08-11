# membar — FEATURES.md（技术参考）

> AI 操作指引见 [AGENTS.md](AGENTS.md)，版本轨迹见 [WBS.md](WBS.md)

## 编译命令（精确）

```bash
swiftc -O -framework AppKit -o membar membar.swift
```

- 需要：macOS Command Line Tools（含 swiftc + macOS SDK + AppKit）
- 不需要：完整 Xcode、SwiftUI、.app 包、code signing（NSStatusBar 裸二进制可跑）
- 架构：arm64（Apple Silicon 原生）

## 菜单栏显示格式

| 元素 | 格式 | 示例 |
|---|---|---|
| 标题 | `{⚠️|🔴}MEM {n}%{ swapX.XG}` | `MEM 62% swap0.8G` |
| 压力标记 | 🟢<60 / 🟡60-85 / 🔴>85（按压力百分比） | |
| swap | >0.5G 才显示 | |

下拉菜单：
1. `内存: x.xG / x.xG (n%)`
2. `压力: normal|warning|critical`
3. `Swap: x.xxG / x.xxG`
4. `---`
5. 业务聚合列表：`{业务} {RSS MB} ({进程数})`，按 RSS 降序
6. "其他"带**子菜单**：前 12 个进程（PID + MB + 命令前 70 字符）
7. `---` + `退出`

刷新周期：5 秒（`Timer.scheduledTimer`）。
| hermes_cli.main gateway | Hermes Gateway |
launchctl list | grep membar
pkill -x membar; sleep 1
cp ~/hermes-workspace/apps/rapidmlx-menubar/membar/com.rapidmlx.membar.plist ~/Library/LaunchAgents/
pkill -x membar; sleep 1
launchctl list | grep membar
plutil -lint ~/Library/LaunchAgents/com.hermes.membar.plist
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.hermes.membar.plist
```

## 业务分类表（当前 rules 全量）

### 业务规则（优先级高，先匹配先赢）

| pattern | 标签 |
|---|---|
| hermes_cli.main gateway | Hermes Gateway |
| api-key-vault | API Key Vault |
| rapid-mlx | Rapid-MLX |
| hermes-vipd | VIP daemon |
| colima / limactl | colima容器 / colima(lima) |
| tincd | tinc VPN |
| Hermes.app / nousresearch.hermes | Hermes桌面 |
| Mos.app | Mos鼠标 |
| WeChat / xinWeChat / wxocr / wxplayer | 微信 / 微信OCR / 微信播放 |
| firefox | Firefox |
| Doubao / doubao | 豆包 |
| ssh-agent | SSH agent |
| watchdogd | 系统看门狗(内核/用户卡死→重启) |

### 系统规则（业务之后）

| pattern | 标签 |
|---|---|
| /System/ /usr/libexec/ /usr/sbin/ /sbin/ /usr/bin/ | 系统 |
| kernel_task | 系统内核 |
| WindowServer / Dock / Finder / ControlCenter / NotificationCenter / SystemUIServer / loginwindow | 系统GUI |
| launchd / configd / backupd / symptomsd / rapportd / hidd | 系统 |
| mds_stores | 系统Spotlight |
| coreaudiod | 系统音频 |

### 兜底

| 条件 | 标签 |
|---|---|
| 含 python | 其他python（再查父进程，父进程归类成功则改归属） |
| 含 bash | 其他bash（同上） |
| 其余 | 其他（子菜单显示明细） |

## 数据源 API

| 数据 | API | 备注 |
|---|---|---|
| 内存总量 | `host_info` HOST_BASIC_INFO `max_mem` | |
| 内存用量 | `host_statistics64` HOST_VM_INFO64 | used = active+inactive+speculative+wired+compressed-purgeable-external |
| 压力等级 | `sysctlbyname` `kern.memorystatus_vm_pressure_level` | **dispatch 位掩码**: 1=normal / 2=warning / 4=critical（XNU 源码确认） |
| 压力百分比 | `sysctlbyname` `kern.memorystatus_level` | 系统内存空闲百分比 0-100，压力=100-它；与 `memory_pressure` 命令同源 |
| swap | `sysctlbyname` `vm.swapusage` `xsw_usage` | used/total/avail |
| 进程列表 | `/bin/ps -axo pid=,ppid=,rss=,command=` | RSS KB → MB /1024 |
| GPU推理(独立类) | `curl 127.0.0.1:8080/metrics` `rapid_mlx_metal_active_memory_bytes` | Metal权重+KV cache，不计入RSS；独立成类，不挂业务 |

## 崩溃史（重要教训）

| 版本 | 症状 | 根因 | 修复 |
|---|---|---|---|
| v0.1 | segfault | `String(format:"%-16s", biz)` Swift String 传 %s | 改 `padding(toLength:)` |
| v0.2 | segfault | 子菜单 `%s` + `%@` 传 String | 全改插值 |

**铁律：字符串格式化用插值，不用 %s/%@。**
