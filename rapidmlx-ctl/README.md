# rapidmlx-ctl

Menu bar **watchdog + control** for your Rapid-MLX server. One LaunchAgent owns the server's whole lifecycle — no server plist needed.

```
RapidMLX： ▶️ ⏸️ ⏏️ 🟢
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

Edit `~/venv/rapidmlx-ctl/server-config.plist` → `ProgramArguments` for model/port/VRAM/cache flags. No recompile needed.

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
