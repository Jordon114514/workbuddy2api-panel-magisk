# 更新日志

## v1.0.0

首个版本，基于 workbuddy2api-panel v1.16.2。

- Magisk / KernelSU / APatch 模块：`customize.sh` 按架构安装 wb2api，`service.sh` 开机启动，`action.sh` 打开面板并显示登录密钥，`uninstall.sh` 停进程并清理。
- `scripts/wb2api.sh`：`boot / watch / start / stop / restart / status / action / url / key / logs`，守护循环 10 秒检查并在崩溃后拉起，实时更新模块描述。
- 配置 `wb2api.conf`：`ENABLED`、`LISTEN`、`DNS_SERVERS`、`PROXY`、`WATCH_INTERVAL`、`EXTRA_ENV`；升级保留。
- Android 适配：`HOME`、`.config -> data/qoder-umid/sdk` 软链、`TZ`、`WB2A_DNS` 默认公共 DNS。
- 数据区 `/data/adb/wb2api`：`app/auths`、`app/data/config.json`、日志、升级前备份；兼容面板「一键更新」（`app/data/bin/` 原地 exec）。
- 构建脚本 `build.ps1` / `build.sh`：经 GitHub 加速源下载上游 Release、SHA-256 校验、打包 arm64-v8a + x86_64 模块 zip。
- 真机/模拟器调试修正（MuMu 模拟器 Android 15 x86_64 + KernelSU 3.2.5）：守护锁改为原子 `mkdir` 并识别 `boot`/`watch` 两种 cmdline，解决 KernelSU 触发两次 service 阶段导致双守护、双启动抢端口；脚本开头补 PATH；locale 取不到时按中文兜底并在每轮重读；随模块附带 `zoneinfo/` 目录，`TZ` 指向 `zoneinfo/<persist.sys.timezone>` 绝对路径、`ZONEINFO` 指向目录，修正日志/定时任务时区（原先 `TZ=Asia/Shanghai` 在 Android 上加载失败回落 UTC）；读取 `/proc/<pid>/cmdline` 改为 `cat ... | tr`（toybox `tr` 直接 `< /proc/<pid>/cmdline` 在目标进程退出时会死循环，导致 `restart` 卡死）；启动 wb2api 的环境变量改在子 shell 内设置，避免污染守护进程的 `TZ`。
