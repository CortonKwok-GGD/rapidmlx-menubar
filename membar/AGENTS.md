# membar — AGENTS.md（AI 操作手册）

> 功能细节见 [FEATURES.md](FEATURES.md)，版本轨迹见 [WBS.md](WBS.md)，人类入口见 [README.md](README.md)

## 项目一句话

macOS 菜单栏内存监控：实时显示内存压力 + swap 用量，点击下拉按**业务**聚合各进程 RSS（Hermes Gateway / Rapid-MLX / 微信 / 系统…）。

## 源码布局

```
membar/
├── membar.swift            # 唯一源码文件（AppKit 单文件，零第三方依赖）
├── com.hermes.membar.plist # LaunchAgent 配置（登录自启 + 崩溃重启）
├── membar                  # swiftc 编译产物（不提交二进制？见 Git 纪律）
├── membar.log              # launchd 输出日志（membar 自身不写日志）
├── AGENTS.md / FEATURES.md / WBS.md / README.md
└── bg_legend.sh 参考        # 旧版 bash 图例（在 ~/hermes-workspace/，非本项目）
```

## 编译与运行

```bash
cd ~/hermes-workspace/apps/membar
swiftc -O -framework AppKit -o membar membar.swift   # 编译（需 macOS CLT，无需 Xcode）
./membar                                              # 手动前台运行（调试用）
```

## LaunchAgent 管理

```bash
# 查看状态
launchctl list | grep membar
# 重启（改代码重编译后）
launchctl kickstart -k gui/$(id -u)/com.hermes.membar
# 卸载
launchctl bootout gui/$(id -u)/com.hermes.membar
```

plist 语义：`RunAtLoad`（登录自启）+ `KeepAlive` 配 `SuccessfulExit=false`（**崩溃才重启**，点"退出"正常退出码 0 不会复活）。

## 核心逻辑（按修改频率排序）

### 1. 业务分类规则 — `classify(_ cmd: String) -> String`（最常改）

顶部 `rules: [(String, String)]` 数组，`cmd.contains(pattern)` 匹配，**先匹配先赢**。顺序：业务规则 → 系统进程规则 → python/bash 兜底 → "其他"。

**加新业务三步：**
1. 在 rules 里加一行（大小写都加，如 `("Doubao", "豆包")` + `("doubao", "豆包")`）
2. 重编译 + 手动跑验证
3. 更新 FEATURES.md 的分类表

**注意顺序陷阱：** 系统规则（`/System/`、`/usr/libexec/` 等路径前缀）必须放在业务规则**之后**——否则 `Hermes.app` 的路径若含 `/System/` 会被误归系统。

### 2. 父进程归类 — `readBusiness()`

进程自身命令不匹配时，查父进程命令再归一次。解决 python 子进程（如 Hermes 桌面的 python@3.11、vipd 的 python3.9）只有 Cellar 路径没有业务关键字的问题。**新增进程归属问题时先看父进程是谁**，别急着加规则。

### 3. 数据读取

- 内存压力：`host_statistics64` + `kern.memorystatus_vm_pressure_level`（**两路同源**：a) `kern.memorystatus_level` = 系统内存空闲百分比 0-100，压力=100-它（与 `memory_pressure` 命令同源，XNU vm_pageout.c:5283 `available_memory*100/total_pages`）；b) `kern.memorystatus_vm_pressure_level` = dispatch 位掩码 1=normal/2=warning/4=critical，见 kern_memorystatus_notify.c convert_internal_pressure_level_to_dispatch_level）
- swap：`vm.swapusage` sysctl
- 进程：`/bin/ps -axo pid=,ppid=,rss=,command=`，排除自身（`membar`、`grep`）
- GPU推理：额外 curl `http://127.0.0.1:8080/metrics` 读 `rapid_mlx_metal_active_memory_bytes`（Metal 权重+KV cache 不计入 RSS），**独立成类**（不挂具体业务，通用；curl 失败不显示该类）

## 已知坑（必读，改代码前）

1. **`String(format:)` 里绝不能用 `%s` / `%@` 传 Swift String → 必 segfault。** 字符串一律用插值 `\(x)` 或 `padding(toLength:)` 对齐。数字 `%.1f`/`%d` 安全。历史上崩过 2 次。
2. **容器 ≠ Mac：** 容器是 Linux 沙箱（无 swiftc/plutil/AppKit），源码改动只在容器写文件，**编译和运行必须用户 Mac 执行**。
3. **macOS 26 GUI 只显示可执行名**（python3/bash），这正是本项目存在的意义——按业务而非进程名聚合。
4. `ps` 输出 `rss` 单位 KB，`/1024` 转 MB。

## 验证标准

- 编译：`swiftc -O -framework AppKit -o membar membar.swift` 退出码 0
- 运行：菜单栏出现 `MEM xx%` 图标，下拉无崩溃
- 分类：已知业务（gateway/微信/豆包）显示正确，无"其他"里混熟面孔

## Git 纪律（本仓库）

- 仓库根：`~/hermes-workspace/apps/membar/`
- **不提交编译产物**：`.gitignore` 含 `membar`（二进制）和 `membar.log`
- Agent 只 commit 不 push（用户 VS Codium 处理 push）
- 修改代码 → 更新 WBS.md → commit 同批
