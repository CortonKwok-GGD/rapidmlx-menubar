# rapidmlx-menubar

> Menu bar control & monitoring for [Rapid-MLX](https://github.com/raullenchai/Rapid-MLX) on Apple Silicon.

Made for **personal Mac mini setups** — one machine that does inference
*and* your daily desktop work. When the same 16 GB RAM runs the model,
the browser and the editor, you want one-click server control and a clear
view of memory pressure, not a fleet-management dashboard. (If you run a
dedicated 24/7 inference box, you probably don't need this.)

Two tiny native Swift menu bar apps — no Xcode project, no Electron, no Python. Compiled with `swiftc` only. Install together for a complete Rapid-MLX desk setup, or use each independently.

![License: MIT](https://img.shields.io/badge/license-MIT-green)
![Platform: macOS Apple Silicon](https://img.shields.io/badge/platform-macOS%20Apple%20Silicon-blue)
![Swift: CLT only](https://img.shields.io/badge/Swift-CLT%20only-orange)

| Tool | What it does | Needs Rapid-MLX? |
|---|---|---|
| [**rapidmlx-ctl**](rapidmlx-ctl/) | Server **watchdog + one-click control**: start / stop / release prefix cache | Yes |
| [**membar**](membar/) | **Memory pressure + per-app breakdown** + GPU inference memory | No (reads `/metrics` for GPU when present) |

---

## 🛡 rapidmlx-ctl — your server's watchdog

Running Rapid-MLX by hand means: `launchctl` gymnastics to start/stop, an orphaned process after a crash, prefix cache eating VRAM until the server wedges. This is the fix — a single menu bar point of control that also keeps the server alive.

```
RapidMLX: ▶️ ⏸️ ⏏️ 🟢
```

| Button | Action |
|---|---|
| **▶️** | Start the server (spawns `rapid-mlx serve` with your exact args) |
| **⏸️** | Release prefix cache — keeps the latest turn, frees ~90% VRAM. Falls back to full clear on stock Rapid-MLX |
| **⏏️** | Stop the server |
| **🟢 🟡 ⚪** | Status light: ready / loading / stopped. Click for full status, watchdog toggle, force actions, errors |

### Watchdog, not a daemon

```
launchd (com.rapidmlx.menubar)
  └─ rapidmlx-ctl menu bar (crash-restart only)
       ├─ spawn → rapid-mlx serve (args from runtime config)
       ├─ every 5s: expected running but dead? → auto-restart
       └─ ⏏️ → kill server process
```

- **One LaunchAgent total.** The server itself no longer needs its own plist — the bar owns its lifecycle.
- **Crash-safe:** if the bar restarts, it re-attaches to a still-running server instead of spawning a duplicate.
- **Exit = clean stop:** quitting the bar stops the server too — no orphans.

### Install (one command)

```bash
git clone https://github.com/CortonKwok-GGD/rapidmlx-menubar.git
cd rapidmlx-menubar/rapidmlx-ctl
bash install.sh      # compiles, deploys runtime to ~/venv/rapidmlx-ctl/, installs LaunchAgent
```

### Runtime config — no hardcoded paths

All server args live in `~/venv/rapidmlx-ctl/server-config.plist` (parallel to your Rapid-MLX venv — dev repo and runtime stay isolated). It's the same shape as a launchd plist's `ProgramArguments`, read at start time — **no recompile, no launchd reload**. Change model, port, VRAM, prefix-cache size, then click ⏏️ and ▶️ to apply:

```xml
<key>ProgramArguments</key>
<array>
    <string>/Users/<you>/venv/rapidmlx/bin/rapid-mlx</string>
    <string>serve</string>
    <string>/Users/<you>/.cache/mlx/models/mlx-community/your-model</string>
    <string>--port</string>
    <string>8080</string>
    <!-- ... any rapid-mlx serve flag ... -->
</array>
<key>StandardOutPath</key>
<string>/Users/<you>/venv/rapidmlx/logs/rapidmlx-out.log</string>
<key>StandardErrorPath</key>
<string>/Users/<you>/venv/rapidmlx/logs/rapidmlx-err.log</string>
```

Full example + common flags table: [`rapidmlx-ctl/README.md`](rapidmlx-ctl/#runtime-config).

### ⏸️ Cache release — smart, not nuclear

- **With the [retain patch](rapidmlx-ctl/#cache-release) (recommended):** `POST /v1/cache/retain?keep=1` evicts all prefix cache *except* the latest turn — most of the VRAM back, conversation context intact.
- **Stock Rapid-MLX:** auto-falls back to `POST /v1/cache/clear`.

---

## 📊 membar — see what Activity Monitor can't

macOS memory reporting hides the interesting part: Metal VRAM (weights + KV cache) is **wired memory that never shows up in any app's RSS**, and the pressure level alone doesn't tell you *what* is eating RAM. membar reads the kernel directly and groups by business logic:

```
Mem: 🟢 32% swap0.0G
```

- **Real pressure %** — from `kern.memorystatus_level`, the same source as `memory_pressure` (not the coarse warn/critical bitmask)
- **Per-business-logic RSS** — `Hermes Gateway`, `Rapid-MLX`, `WeChat`, `colima VM`, system… parent-process aware, unknown processes get parent hints
- **GPU inference memory** — `rapid_mlx_metal_active_memory_bytes` from Rapid-MLX `/metrics`, shown as a separate `GPU inference` line (never double-counted with RSS)
- **Swap at a glance** — hidden from the title bar when < 0.5G, full detail in the menu

### Install

```bash
cd rapidmlx-menubar/membar
bash install.sh      # runtime → ~/venv/membar-ctl/, isolated from the repo
```

Config: `~/venv/membar-ctl/membar-config.plist`

```xml
<key>MetricsURL</key>  <string>http://127.0.0.1:8080/metrics</string>  <!-- GPU metrics source -->
<key>Interval</key>    <integer>3</integer>                             <!-- sample interval (s) -->
```

---

## Requirements

- macOS on Apple Silicon (Metal GPU metrics)
- Xcode Command Line Tools (`swiftc`) — no Xcode project, no build system
- Rapid-MLX serving on `127.0.0.1:8080` (port configurable)

## Screenshots

Menu bar (both tools):

![Menu bar](docs/screenshots/menubar-toolbar.png)

rapidmlx-ctl dropdown (server status, watchdog toggle, force actions):

![rapidmlx-ctl menu](docs/screenshots/rapidmlx-ctl-menu.png)

membar dropdown (pressure, per-business RSS, GPU inference, swap):

![membar menu](docs/screenshots/membar-menu.png)

## License

MIT
