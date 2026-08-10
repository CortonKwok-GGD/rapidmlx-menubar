# membar

Menu bar **memory pressure + per-app breakdown** monitor for macOS (Apple Silicon), built for the Rapid-MLX workstation.

```
Mem: 🟢 32% swap0.0G
```

## What it shows

- **Real pressure %** — `kern.memorystatus_level`, same source as `memory_pressure`, rendered with color thresholds (🟢 <60, 🟡 60–85, 🔴 >85)
- **Per-business RSS aggregation** — groups processes by business logic (`Hermes Gateway`, `Rapid-MLX`, `WeChat`, `colima VM`, system…) instead of raw process names; unknown processes get parent-process hints
- **GPU inference memory** — reads `rapid_mlx_metal_active_memory_bytes` from Rapid-MLX `/metrics`, shown as `GPU inference` line. Metal weights never appear in any app RSS — this is the only place you'll see them
- **Swap** — hidden from title when < 0.5G, detailed in menu

## Install

```bash
bash install.sh
```

Runtime → `~/venv/membar-ctl/` (isolated from the repo), LaunchAgent `com.rapidmlx.membar`.

## Config

`~/venv/membar-ctl/membar-config.plist`

```xml
<key>MetricsURL</key>  <string>http://127.0.0.1:8080/metrics</string>
<key>Interval</key>    <integer>3</integer>
```

Point `MetricsURL` at any Prometheus-style endpoint exposing `rapid_mlx_metal_active_memory_bytes`, or remove it to skip GPU tracking.

## Requirements

- macOS Apple Silicon
- Xcode Command Line Tools

MIT License.
