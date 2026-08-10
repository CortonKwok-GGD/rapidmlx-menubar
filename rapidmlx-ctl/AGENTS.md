# rapidmlx-ctl — rapid-mlx 服务看护工具条

## 架构 (2026-08-10 v0.4)
bar 是 rapid-mlx server 的唯一看护者, 不再使用 com.hermes.rapidmlx-server.plist:
```
launchd (com.hermes.rapidmlx-ctl.plist, 崩溃自动重启)
  └─ rapidmlx-ctl 菜单栏 (常驻)
       ├─ spawn → rapid-mlx serve 子进程 (参数读 runtime 配置, PID → ~/venv/rapidmlx-ctl/rapidmlx-server.pid)
       ├─ 看护: 期望运行但进程死 → 自动拉起 (每5s)
       └─ ⏏️ → kill 子进程 (SIGTERM + SIGKILL 兜底)
```

## Runtime 配置 (不硬编码)
- 配置: `~/venv/rapidmlx-ctl/server-config.plist` (与 rapidmlx venv 平行, XML/plist 格式)
- repo 模板: `server-config.plist` → install.sh 复制到 runtime
- 改 server 参数 (模型/端口/显存/前缀缓存) 只改这个文件, 不用重编译 bar
- 解析: Swift 原生 PropertyListSerialization, 零第三方依赖

## 作用
菜单栏三按钮排一行控制 rapid-mlx 服务 (按运行状态置灰):
- ▶️ 启动: 未运行时可用 → spawn 子进程 (参数读 runtime 配置)
- ⏸️ 释放缓存: 运行中可用 → POST /v1/cache/retain?keep=1 (保留最近1回合, 释放~90%)
- ⏏️ 退出: 运行中可用 → kill 子进程
- 🟢/🟡/⚪ 信息灯: 就绪/加载中/未运行, 点击看状态/看护开关/强制操作/错误

## 编译与安装
```bash
cd ~/hermes-workspace/apps/rapidmlx-ctl
bash install.sh
# install.sh 做: 编译 + 部署 runtime 配置 + 装 LaunchAgent
```

## 服务接口 (XNU/Rapid-MLX 源码依据)
- 状态检测: 进程存活 (kill -0 PID) = 服务在管; `GET /health` 200 = 就绪 (加载中 health 挂但进程活 → 🟡, 不误杀)
- 启动: bar 读 `~/venv/rapidmlx-ctl/server-config.plist` ProgramArguments → Process spawn, PID → rapidmlx-server.pid
- 释放 cache: `POST http://127.0.0.1:8080/v1/cache/retain?keep=1` → scheduler.evict_prefix_cache_except_latest(retain=1) (admin_router; 判断成功用 HTTP 200)
- 退出: kill PID (SIGTERM + SIGKILL 兜底), 删 PID 文件
- 看护: 每5s watchdogTick, wantRunning && 进程死 → startServer 自动拉起
- bar 崩溃重启: 接管已有 server (进程活 → wantRunning=true), 不重复 spawn

## 服务端依赖
- 需要 Rapid-MLX patch: scheduler.py 的 `evict_prefix_cache_except_latest(retain:)` + health.py 的 `/v1/cache/retain` 端点
- 部署: `bash ~/hermes-workspace/Rapid-MLX/ops/deploy_rapidmlx.sh` (pip install + 重启)

## 注意事项
- 退出看护 (菜单"退出看护") = 同时停 server, 不留孤儿进程
- server 参数改动: 编辑 ~/venv/rapidmlx-ctl/server-config.plist → 点 ⏏️ → 点 ▶️ (或重启 bar)
- 旧 com.hermes.rapidmlx-server.plist 可删除
