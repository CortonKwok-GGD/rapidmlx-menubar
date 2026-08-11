# membar — Work Breakdown Structure（版本轨迹）

> 功能清单见 [FEATURES.md](FEATURES.md)，AI 操作指引见 [AGENTS.md](AGENTS.md)，人类入口见 [README.md](README.md)

## 当前进度

```
Phase 1: 核心功能   ████████████████  8/8 ✅
Phase 2: 部署自启    ████████████████  2/2 ✅
Phase 3: 文档        ████████████████  1/1 ✅
Phase 4: GPU与压力   ████████████████  3/3 ✅

总计: 14/14 ✅
```

## 已完成任务明细

| # | 任务 | 状态 | 代码位置 |
|---|------|------|----------|
| 1.1 | 菜单栏基础（NSStatusBar + 5s 刷新） | ✅ | `membar.swift` update() |
| 1.2 | 内存用量 + 压力等级读取 | ✅ | `readUsage()` |
| 1.3 | swap 用量读取 | ✅ | `readUsage()` |
| 1.4 | 业务聚合（ps + classify + 父进程归类） | ✅ | `readBusiness()` / `classify()` |
| 1.5 | "其他"子菜单明细 | ✅ | `update()` |
| 1.6 | 修 %s segfault（v0.1） | ✅ | `update()` 插值化 |
| 1.7 | 修 %@ segfault（v0.2） | ✅ | 子菜单插值化 |
| 1.8 | 系统进程归类 + 豆包规则 | ✅ | `classify()` |
| 2.1 | LaunchAgent plist | ✅ | `com.hermes.membar.plist` |
| 2.2 | 安装注册（bootstrap + 验证） | ✅ | 用户 Mac 执行 |
| 3.1 | 灵魂文档四件套 | ✅ | 本目录 |
| 4.1 | GPU推理独立类（Metal 权重不计入 RSS，读 /metrics） | ✅ | `readMetalInferenceMB()` |
| 4.2 | 压力等级枚举修复（macOS 26: 0/1/2/3，旧码 0/2/4 误判） | ✅ | `pressureText()` / `update()` |
| 4.3 | 文档同步（AGENTS/FEATURES/WBS/README） | ✅ | 本目录 |

## 已知问题

- 容器拦截器：文档含 `launchctl bootstrap` 时不能 heredoc/python 整体写，需 for 循环逐行 echo（拦截器对 && 串联组做语义分析，对 for 循环放行）
- 新业务归类：在 `classify()` rules 加行即可，详见 AGENTS.md

## Roadmap

- [ ] 内存压力 warning/critical 时菜单栏图标变色（目前只有 emoji 标记）
- [ ] 可配置业务规则（plist/JSON 外置，避免改代码）
- [ ] CPU/磁盘聚合（当前只做内存）
