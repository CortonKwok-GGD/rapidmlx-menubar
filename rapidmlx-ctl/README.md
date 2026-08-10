# rapidmlx-ctl

Menu bar **watchdog + control** for your Rapid-MLX server. One LaunchAgent owns the server's whole lifecycle — no server plist needed.

```
RapidMLX: ▶️ ⏸️ ⏏️ 🟢
```

- **▶️** start — spawns `rapid-mlx serve` with args from runtime config
- **⏸️** release prefix cache — keeps latest turn, frees ~90% VRAM
- **⏏️** stop — kills the server process
- **🟢/🟡/⚪** status light — ready / loading / stopped; click for details

## Install

```bash
bash install.sh
```

Compiles, deploys to `~/venv/rapidmlx-ctl/` (isolated from the repo), installs the LaunchAgent `com.rapidmlx.menubar`.

## Runtime config

The server's startup arguments live in `~/venv/rapidmlx-ctl/server-config.plist`
— the same shape as a classic launchd plist's `ProgramArguments`, but read
by the menu bar at start time, so **no recompile and no launchd reload**.
Change model, port, VRAM, cache flags, then click ⏏️ and ▶️ (or restart the
bar) to apply.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>ProgramArguments</key>
    <array>
        <!-- executable + args: the exact `rapid-mlx serve ...` line you'd run by hand -->
        <string>/Users/<you>/venv/rapidmlx/bin/rapid-mlx</string>
        <string>serve</string>
        <string>/Users/<you>/.cache/mlx/models/mlx-community/your-model</string>
        <string>--host</string>
        <string>0.0.0.0</string>
        <string>--port</string>
        <string>8080</string>
        <string>--gpu-memory-utilization</string>
        <string>0.82</string>
        <string>--enable-prefix-cache</string>
        <string>--prefix-cache-size</string>
        <string>256</string>
        <!-- add any other rapid-mlx serve flags you use -->
    </array>
    <key>StandardOutPath</key>
    <string>/Users/<you>/venv/rapidmlx/logs/rapidmlx-out.log</string>
    <key>StandardErrorPath</key>
    <string>/Users/<you>/venv/rapidmlx/logs/rapidmlx-err.log</string>
</dict>
</plist>
```

`install.sh` deploys a template with `__HOME__` placeholders and expands
them to your home directory on first install — edit the deployed file at
`~/venv/rapidmlx-ctl/server-config.plist` afterwards.

Common flags you'll likely tweak:

| Flag | Example | Why |
|---|---|---|
| `--port` | `8080` | server endpoint (must match `MetricsURL` in membar if used) |
| `--gpu-memory-utilization` | `0.82` | how much of Metal memory the engine may use |
| `--prefix-cache-size` | `256` | max prefix-cache entries — the pool ⏸️ releases from |
| `--max-tokens` | `9000` | max output tokens |
| `--max-num-seqs` | `2` | concurrent sequences — lower = less memory pressure on a 16 GB mini |
| `--cache-memory-mb` | `1200` | prefix-cache memory budget in MB |

## Cache release

<a name="cache-release"></a>

Two modes, auto-negotiated:

1. **Retain (recommended):** `POST /v1/cache/retain?keep=1` — evicts all prefix cache except the latest turn. Requires a small patch to Rapid-MLX:
   - `vllm_mlx/scheduler.py` — add `evict_prefix_cache_except_latest(retain:)`
   - `vllm_mlx/routes/health.py` — add `POST /v1/cache/retain?keep=N` (admin router)
2. **Stock fallback:** if retain returns non-200, the bar automatically calls `POST /v1/cache/clear` (full clear) — works on unpatched upstream.

## Watchdog behavior

- Every 5s: if the server was expected running but the process is dead → auto-restart.
- During model load (health not ready but process alive) → shown as 🟡, **not** killed (no restart loops).
- Bar crash → LaunchAgent restarts it; it re-attaches to the still-running server instead of spawning a duplicate.
- Quitting the bar stops the server too (no orphans).

## Requirements

- Rapid-MLX server stack installed at `~/venv/rapidmlx/` (adjust in config)
- Xcode Command Line Tools

MIT License.
