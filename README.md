# rapidmlx-menubar

Menu bar tools for the [Rapid-MLX](https://github.com/raullenchai/Rapid-MLX) local AI engine on Apple Silicon.

Two lightweight Swift menu bar apps, no Xcode required (compile with `swiftc`). They work great together, but each can be installed independently.

| Tool | Purpose | Depends on |
|---|---|---|
| **rapidmlx-ctl** | Watchdog + control for the Rapid-MLX server: start / stop / release prefix cache | Rapid-MLX server |
| **membar** | Memory pressure monitor with per-app aggregation + GPU inference memory | Optional (reads Rapid-MLX `/metrics` for GPU) |

---

## rapidmlx-ctl — server watchdog in the menu bar

Single point of control for your Rapid-MLX server, replacing a LaunchAgent for the server itself:

```
launchd (com.rapidmlx.menubar)
  └─ rapidmlx-ctl menu bar (always running)
       ├─ spawn → rapid-mlx serve (args from runtime config, PID → ~/venv/rapidmlx-ctl/rapidmlx-server.pid)
       ├─ watchdog: if server dies while expected running → auto-restart (every 5s)
       └─ ⏏️ → kill server process
```

### Menu bar

```
RapidMLX： ▶️ ⏸️ ⏏️ 🟢
```

- **▶️** start server (enabled when stopped)
- **⏸️** release prefix cache — keeps the most recent turn, frees ~90% (falls back to full clear on stock Rapid-MLX)
- **⏏️** stop server
- **🟢 / 🟡 / ⚪** info light: ready / loading / stopped — click for status, watchdog switch, force actions, errors

The bar is itself managed by a LaunchAgent with `KeepAlive` (restart on crash only). When the bar restarts, it re-attaches to a still-running server instead of spawning a duplicate.

### Install

```bash
git clone https://github.com/<you>/rapidmlx-menubar.git
cd rapidmlx-menubar/rapidmlx-ctl
bash install.sh
```

`install.sh` does: compile → deploy runtime files to `~/venv/rapidmlx-ctl/` (parallel to your Rapid-MLX venv — dev and runtime stay isolated) → install LaunchAgent.

### Runtime config — no hardcoded paths

Edit `~/venv/rapidmlx-ctl/server-config.plist` to change model, port, VRAM, prefix cache size, etc. Restart the bar (or stop + start the server) to apply:

```xml
<key>ProgramArguments</key>
<array>
    <string>/Users/<you>/venv/rapidmlx/bin/rapid-mlx</string>
    <string>serve</string>
    <string>/Users/<you>/.cache/mlx/models/mlx-community/your-model</string>
    ...
</array>
```

### Cache release

- **With patch (recommended):** `POST /v1/cache/retain?keep=1` keeps the latest turn and evicts the rest. Add this to your Rapid-MLX fork:
  - `vllm_mlx/scheduler.py`: `evict_prefix_cache_except_latest(retain:)`
  - `vllm_mlx/routes/health.py`: `POST /v1/cache/retain?keep=N` endpoint
- **Stock Rapid-MLX:** automatically falls back to `POST /v1/cache/clear`.

---

## membar — memory pressure + per-app breakdown

Menu bar memory monitor: real pressure percentage (from `kern.memorystatus_level`, same source as the `memory_pressure` command) + swap + per-business-logic RSS aggregation + GPU inference memory from Rapid-MLX `/metrics`.

### Menu bar

```
内存：🟢压力 32% swap0.0G
```

Dropdown shows: per-app memory (grouped by business logic — e.g. `Hermes Gateway`, `Rapid-MLX`, `微信`, `colima容器`, system), GPU inference memory, swap details, unknown processes with parent hints.

### Install

```bash
cd rapidmlx-menubar/membar
bash install.sh
```

Runtime files go to `~/venv/membar-ctl/` (isolated from the dev repo). Config at `~/venv/membar-ctl/membar-config.plist`:

```xml
<key>MetricsURL</key>  <string>http://127.0.0.1:8080/metrics</string>  <!-- GPU metrics source -->
<key>Interval</key>    <integer>3</integer>                             <!-- sample interval (s) -->
```

---

## Requirements

- macOS with Apple Silicon (Metal GPU metrics)
- `swiftc` (Xcode Command Line Tools) — no Xcode project needed
- Rapid-MLX server running on `127.0.0.1:8080` (configurable)

## License

MIT
