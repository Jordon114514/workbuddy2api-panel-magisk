# AGENTS.md

给 AI 编程工具（Codex、Cursor、Claude Code、Copilot 等）和贡献者看的仓库操作规范。改代码前先读完本文件，再按「修改前必读」的顺序打开对应文件。

## 1. 项目定位

- 本仓库是 [workbuddy2api-panel](https://github.com/yreidev/workbuddy2api-panel) 的**非官方 Magisk / KernelSU / APatch 模块封装**：把上游 Release 的预编译 `wb2api` 二进制与一套启动/守护/安装脚本打成可刷入的 zip，让网关在 Android 上开机自启。
- **不修改、不复制上游 Go 源码**。`wb2api` 二进制来自上游 Release（`v1.16.2` 起），构建时按 `checksums.txt` 校验 SHA-256；上游 `LICENSE` / `NOTICE` 随 zip 分发到 `docs/`，安装后复制到 `/data/adb/wb2api/app/`。
- 模块自身脚本以 AGPL-3.0-only 授权（文件头有 SPDX 声明）。改动、分发时保留上游署名与链接。
- 本仓库只做「部署与生命周期」：安装、开机自启、守护、状态展示、操作按钮、配置环境、卸载。网关功能（面板、账号池、API 兼容层、面板一键更新）一律交给上游二进制，不要在本仓库里重写或打补丁。

## 2. 目录地图

| 路径 | 职责 |
|---|---|
| `module.prop` | 模块元数据。`id=workbuddy2api-panel`、`version=v1.0.0 (wb2api v1.16.2)`、`versionCode` 日期序号；**不要**手写 `updateJson=`（由构建注入） |
| `customize.sh` | 安装脚本（`SKIPUNZIP=1`）：多语言、按 ABI 选 `bin/<abi>/wb2api`、停旧进程、备份、解压、权限、软链、保留 `wb2api.conf` |
| `service.sh` | 开机入口：读 `$MODDIR/disable`/`remove`，`exec sh wb2api.sh boot` |
| `action.sh` | 模块「操作」按钮：`exec sh wb2api.sh action` |
| `uninstall.sh` | 卸载：`wb2api.sh stop`，兜底清理残留进程，删除 `/data/adb/wb2api` |
| `scripts/wb2api.sh` | 核心控制脚本：`boot / watch / start / stop / restart / status / action / url / key / logs`，守护循环，写模块描述 |
| `scripts/wb2api.conf` | 默认模块配置（`ENABLED / LISTEN / DNS_SERVERS / PROXY / WATCH_INTERVAL / EXTRA_ENV`），仅首次安装写入 |
| `zoneinfo/` | IANA 时区文件（598 个，取自 Go `lib/time/zoneinfo.zip`），`ZONEINFO` 指向目录、`TZ` 指向对应文件的绝对路径 |
| `build.sh` / `build.ps1` | 构建：下载上游 Release（默认加速源 `v4.gh-proxy.org`，`MIRROR=""` 直连）、SHA-256 校验、组装 staging、写版本、打 zip |
| `update.json` | Magisk 模块更新源（`version/versionCode/zipUrl/changelog`，`zipUrl` 走 `ghfast.top` 加速） |
| `.github/workflows/release.yml` | 推 `v*` 标签 → 构建 → 上传 artifact → 发布 Release（注入 `updateJson`） |
| `README.md` / `CHANGELOG.md` | 使用说明（含 MuMu 实测记录与 FAQ）/ 版本日志 |
| `screenshots/` | 调试留证截图，不进 zip |
| `LICENSE` / `NOTICE` | AGPL-3.0 正文 / 上游署名条款 |
| `.cache/` `build/` `dist/` | 构建缓存与产物，已 gitignore，**不要提交** |

运行时目录（设备上，不是仓库）：

```
/data/adb/modules/workbuddy2api-panel   模块本体（module.prop, service.sh, action.sh, uninstall.sh）
/data/adb/wb2api/                       持久化数据
├── bin/wb2api                          当前分发的二进制（面板一键更新装的在 app/data/bin/wb2api）
├── scripts/wb2api.sh                   控制脚本
├── wb2api.conf                         模块配置（升级保留）
├── zoneinfo/                           时区目录
├── app/                                HOME：auths/、data/config.json、data/bin/、.config -> data/qoder-umid/sdk
├── logs/wb2api.log  logs/watchdog.log
├── run/wb2api.pid  watchdog.pid  watch.lock  version
└── backup/                             升级前备份
```

## 3. 修改前必读

改任何东西之前，按顺序读：

1. `README.md` 的「已在 MuMu 模拟器实测」与「常见问题」——里面列的坑都真实踩过。
2. `scripts/wb2api.sh`——所有生命周期逻辑都在这里；注意 `proc_cmdline()`、`is_wb2api_proc()`、`is_watch_proc()`、`acquire_watch_lock()`、`start_service()` 的注释。
3. `customize.sh`（安装/升级/保留策略）。
4. `module.prop`、`scripts/wb2api.conf`、`build.sh`、`build.ps1`、`update.json`。

改版本相关字段时，四处要同步：`module.prop`（`version` 括号里的上游版本、`versionCode`）、`CHANGELOG.md`、`build.sh` 的 `VERSION`、`build.ps1` 的 `-Version`，以及 `update.json` 的 `version` / `versionCode` / `zipUrl`（新标签时）。`update.json` 里的 `zipUrl` 文件名必须与 `build.*` 产物名 `workbuddy2api-panel-magisk-v<模块版本>.zip` 一致，且 tag 与 `version` 一致。

## 4. 写代码的规矩（硬性）

**Shell（`customize.sh`、`service.sh`、`action.sh`、`uninstall.sh`、`scripts/wb2api.sh`）**

- 只写 POSIX sh / Android mksh 兼容语法：`[ ]`、`case`、`$(...)`、`$((...))`；不要用 `[[ ]]`、数组、`local`、bash 函数导出。shebang 用 `#!/system/bin/sh`。
- 只能依赖 Android 自带的 `sh`、`toybox` 工具（`sed`、`grep`、`head`、`tail`、`sleep`、`cat`、`tr`、`wc`、`date`、`netstat`）与 `am`。不要引入 `jq`、`python`、`curl`、`awk`（`awk` 仅允许出现在构建脚本里）。设备上**没有** `unzip`（只在安装器里可用）。
- **读 `/proc/<pid>/cmdline` 必须写成 `cat "/proc/$pid/cmdline" 2>/dev/null | tr '\0' ' '`**。禁止 `tr ... < /proc/<pid>/cmdline`：toybox `tr` 在目标进程读取期间退出时会原地死循环（procfs 该文件不给 EOF），`restart` 会卡死。新增任何扫描 `/proc` 的代码都照这个写。
- 脚本开头先把 PATH 补齐：`export PATH="/system/bin:/system/xbin:/vendor/bin:/data/adb/ksu/bin:/data/adb/magisk:${PATH:-/system/bin}"`。部分模块管理器执行 `service.sh` 时环境很精简。
- 启动 wb2api 的环境变量（`HOME`、`TZ`、`ZONEINFO`、`WB2A_*`、代理、`EXTRA_ENV`）**只在启动子 shell 里 export**，不要污染守护进程自身环境（否则守护日志里的 `date` 用错 TZ）。
- **守护必须单实例**：用原子 `mkdir "$RUN_DIR/watch.lock"` 抢锁（`acquire_watch_lock`），不要只靠 pid 文件存在性。KernelSU 3.x 会把 service 阶段触发两次，且 `service.sh` 用 `exec` 后 cmdline 是 `boot` 而不是 `watch`——`is_watch_proc` 必须同时匹配 `*wb2api.sh*watch*` 与 `*wb2api.sh*boot*`。
- 识别 wb2api 进程要同时覆盖 `$BIN`（`/data/adb/wb2api/bin/wb2api`）和面板一键更新后的 `$APP_DIR/data/bin/wb2api`（原地 `execve`，PID 不变）。
- `ENABLED=0`、`stop`、`remove` 标记、`disable` 标记都要有明确退出路径；守护退出要让 lock 与 pid 文件被清理（`trap` + 正常退出都清）。
- 守护循环每轮重新 `reload_conf`（配置改动 10 秒内生效）并 `detect_locale`（开机早期 `persist.sys.locale` 可能为空，默认按中文）。
- 不要对 `$WB_DIR/app` 的用户数据做破坏性操作：升级只覆盖 `bin/wb2api`、`scripts/wb2api.sh`、`zoneinfo/`；`wb2api.conf` 只在不存在时写入；`app/`、`logs/`、`backup/` 不动。
- 写文件用 `printf`/`cat tmp > target` 等安全方式；改 `module.prop` 的 `description=` 时不要用 `sed -i` 拼用户可控字符串（用 `set_desc` 的逐行重写）。
- 注释、日志、用户可见文案用中文；描述/状态按 locale 区分中英文。

**安装器（`customize.sh`）**

- 依赖 Magisk/KernelSU/APatch 安装器提供的变量：`MODPATH`、`TMPDIR`、`ZIPFILE`、`ARCH`、`abort`、`ui_print`；不依赖 `set_perm` 等 Magisk 专有函数（用 `chmod`/`chown`）。
- 架构映射：`arm64|aarch64 → arm64-v8a`，`x64|x86_64|amd64 → x86_64`，`arm|armv7l|armv8l → armeabi-v7a`，`x86 → x86`（包内没有的架构要 `abort` 并给出说明）。
- 安装和卸载里的 `/proc` 扫描用第 4 节的 `cat | tr` 写法；先停进程、再备份、再替换；`remove`/`disable` 由管理器处理。
- 安装完成后更新 `module.prop` 的 `description` 为「等待重启」提示，并打印面板地址获取方式。

**构建脚本（`build.sh` / `build.ps1`）**

- 必须校验上游 `checksums.txt` 的 SHA-256，校验失败删除缓存并中止。
- 两份脚本行为保持一致：staging 条目、zip 条目清单、自检清单（`module.prop`、四个入口脚本、`scripts/*`、`zoneinfo/Asia/Shanghai`、各架构 `bin/<abi>/wb2api`）。
- `build.ps1` 必须保存为 **UTF-8 with BOM**（Windows PowerShell 5.1 读无 BOM 的 UTF-8 中文会解析失败）；用 `edit` 工具改过之后检查文件头三个字节 `239,187,191`，缺了就补。`build.ps1` 里避免 3 参数 `Join-Path`（PS 5.1 不支持）。
- 模块 zip 不含 `.cache`、`build`、`dist`、`screenshots`；本地产物名固定 `dist/workbuddy2api-panel-magisk-v<模块版本>.zip`。
- 可选注入：`UPDATE_JSON`（bash）/ `-UpdateJson`（PowerShell）→ zip 内 `module.prop` 追加 `updateJson=`；`VERSION`/`-Version` 指定上游 wb2api 版本；`MIRROR`/`-Mirror` 指定加速源（空字符串 = 直连）。

**测试脚本（临时验证，不提交）**

- 静态检查：Git Bash 下 `bash -n customize.sh service.sh action.sh uninstall.sh scripts/wb2api.sh build.sh`。
- 纯函数测试可在 PC 上用 sed 截掉 `scripts/wb2api.sh` 末尾的 `case "$1" in` 调度块后 source 来做（见历史做法：`resolve_url`、`get_key`、`update_desc`），但最终必须上模拟器验证。

## 5. 调试流程（MuMu 模拟器，x86_64 + KernelSU）

每次动完脚本按下面走一遍；不要让未验证的改动进入提交。

1. **看设备**：`adb devices` 必须看到 `127.0.0.1:16384`（MuMu 12/15；同时可能还连着 `:5555`、`:7555`，同一个设备，任选其一）。没有就 `adb connect 127.0.0.1:16384`，不要假设端口。
2. **确认环境**（别假设）：`getprop ro.build.version.release`、`ro.product.cpu.abi`、`/data/adb/ksud -V`、`ls /data/adb/modules`。当前已知：Android 15 / SDK 35 / x86_64 / KernelSU 3.2.5。
3. **在本机改完**：`bash -n` 全过；需要新 zip 时 Git Bash 里 `bash build.sh`（缓存在 `.cache/`，第二次很快）或 PowerShell `powershell -ExecutionPolicy Bypass -File build.ps1`。两份都至少各跑一次（改动涉及构建脚本时）。
4. **刷入**：`adb push dist/workbuddy2api-panel-magisk-v1.0.0.zip /data/local/tmp/wb2api-module.zip`，`adb shell /data/adb/ksud module install /data/local/tmp/wb2api-module.zip`，看 customize 输出；首次或升级都要能过。
5. **重启**：`adb reboot`，然后轮询 `getprop sys.boot_completed`（**不能少于 3 分钟**，MuMu 重启有时要 3 分钟以上才回到 1；轮询期间 `adb shell` 可能短暂失败，正常）。重启后等 ~14 秒再检查。
6. **验证清单**（全部要过）：
   - `ps -ef | grep wb2api | grep -v grep` → 恰好 1 个守护（cmdline 以 `wb2api.sh boot` 或 `watch` 结尾）+ 1 个 `wb2api -config ...`；`tail /data/adb/wb2api/logs/watchdog.log` 若出现「已有守护进程在运行，本次启动退出」说明双触发被锁挡住（正常）。
   - `grep description /data/adb/modules/workbuddy2api-panel/module.prop` → 运行中 + URL + PID（中文 locale）。
   - `tail -3 /data/adb/wb2api/logs/wb2api.log` → 时间是**本地时间**（如 13:24 而不是 05:24 UTC）；含 `listening on :7863 (api_key=true)`。
   - `sh /data/adb/wb2api/scripts/wb2api.sh status|key|url|logs 5` 正常。
   - 宿主机 `adb forward tcp:17863 tcp:7863` 后 `http://127.0.0.1:17863/panel/` 返回 200（标题 `WorkBuddy2API · 控制台`）；`/healthz` 在没有账号时返回 503 是**预期**（不是 bug）；`/v1/models` 无鉴权 401。
   - `/data/adb/wb2api/run/wb2api.pid` 与 `/proc/<pid>/environ` 里 `HOME`、`TZ=/data/adb/wb2api/zoneinfo/Asia/Shanghai`、`ZONEINFO=/data/adb/wb2api/zoneinfo`、`WB2A_DNS` 正确；`WB2A_LISTEN` 仅当 `wb2api.conf` 的 `LISTEN` 非空时出现。
   - `timeout 60 sh /data/adb/wb2api/scripts/wb2api.sh restart` → rc=0（**必须用 `timeout` 包住**，防止再出现 proc 死循环把 adb shell 卡死）；`status` 中 PID 与守护 PID 都变了、仍各只有一个。
   - `kill -9 $(cat run/wb2api.pid)` → ≤12 秒后新 PID 被拉起。
   - 改 `wb2api.conf`（`LISTEN=127.0.0.1:17864` / `ENABLED=0` / `ENABLED=1`）→ 重启或 ≤20 秒内生效，`status` 的 URL / 描述同步变化；测完把 `LISTEN=` 改回留空、`ENABLED=1`。
   - `stop` → 进程清空、描述「已停止」；`start` → 恢复。
   - `ksud module action workbuddy2api-panel` → 输出面板地址 + 密钥，Chrome 打开 `/panel/#/accounts`。
   - 升级测试：再次 `ksud module install` 同一/新 zip → 输出有「正在停止…」「正在备份配置」，`backup/` 多出 `config.json` 与 `wb2api.conf`，`api_key` 与 `wb2api.conf` 不变。
   - 卸载测试：`ksud module uninstall workbuddy2api-panel` → 守护日志立刻出现「模块已标记卸载，守护退出」；重启后 `/data/adb/modules/workbuddy2api-panel` 与 `/data/adb/wb2api` 都不存在、无残留 wb2api 进程。测完**重新安装 + 重启**，让模拟器保持可用状态。
7. **adb shell 引号**：Windows PowerShell 下把带 `$()`、`|`、括号的复杂设备命令写进 `.sh` 文件 `adb push` 再 `adb shell sh /data/local/tmp/x.sh`；直接在 `adb shell "..."` 里拼会被 PS 和 adb 二次解析弄坏（`$(cat …)` 会先在 PC 上执行）。
8. **收尾**：删掉 `/data/local/tmp/` 下临时脚本与 zip；`git status` 应只有源码改动；不要提交 `.cache/build/dist`。

**面板一键更新路径**：上游 `internal/selfupdate` 把新版本装到 `app/data/bin/wb2api`，启动时原地 `execve`（PID 不变），`WB2A_BASE_EXE` 记录基线；守护的 pid 文件因此依然有效。任何改 `is_running` / 停止逻辑的改动都要记得保留 `$OVERRIDE_BIN` 的匹配。

**模拟器网络**：若设备内 App 忽然上不了网而 `ping` 通，检查 `settings get global http_proxy` 是否残留在没监听的本机端口（如 `127.0.0.1:8888`）。清除：`settings put global http_proxy :0` + `settings delete global global_http_proxy_host` + `settings delete global global_http_proxy_port`。官方公告拉取报 `x509: certificate signed by unknown authority` 通常是环境里的抓包代理/证书问题（本机装过 netsniff-mitm-ca 模块），不是模块 bug，日志里该报错不致命。

## 6. 提交与发布流程

- 提交信息：中文，沿用 `feat:` / `fix:` / `docs:` / `chore:` / `build:` / `ci:` 前缀，一句话说清改了什么（如 `fix: 修复 toybox tr 读 /proc/cmdline 死循环`）。
- **用户没明确要求提交/推送时，不要 commit、不要 push、不要打 tag**；需要时用 `git status` 确认只包含源码（`dist/`、`.cache/`、`build/` 已被忽略）。
- 发版：同步 `module.prop`（`version`、`versionCode`）、`CHANGELOG.md`、`update.json`（`version`、`versionCode`、`zipUrl` 的文件名与 tag 路径）和 `build.*` 的默认上游版本 → 提交 → `git tag vX.Y.Z` → `git push origin main` + `git push origin vX.Y.Z` → `.github/workflows/release.yml` 构建并发布 Release（组件 zip + 注入 `updateJson`）；用 `gh run watch <id> --exit-status` 等到成功，用 `gh release view vX.Y.Z` 核对资产存在。
- 本地最终 `dist/` zip 应与 Release 资产同源：有 `UPDATE_JSON` 时本地也带 `UPDATE_JSON=... bash build.sh` 重建一次。
- 仓库为 public：https://github.com/Jordon114514/workbuddy2api-panel-magisk 。GitHub 操作用已登录的 `gh` CLI（账号 `Jordon114514`）。

## 7. 已知坑速查

| 现象 | 原因 | 处理 |
|---|---|---|
| 两个守护、日志 `bind: address already in use` | KernelSU 触发两次 service 阶段；`boot` cmdline 不被识别为守护 | 原子 `mkdir` 锁 + `is_watch_proc` 匹配 `boot`/`watch` |
| `restart` 卡死、adb shell 无返回 | `tr < /proc/<pid>/cmdline` 死循环（目标进程刚退） | `cat ... | tr`；命令外包 `timeout` |
| wb2api 日志是 UTC 少 8 小时 | Android 无 `/usr/share/zoneinfo`，Go 加载 `TZ=Asia/Shanghai` 失败 | 模块带 `zoneinfo/`，`TZ=/data/adb/wb2api/zoneinfo/<zone>` 绝对路径，`ZONEINFO` 指目录 |
| 模块描述启动初期是英文 | 开机早期 `persist.sys.locale` 为空 | `detect_locale` 空值默认中文，每轮重读 |
| 面板地址显示但打不开 | `LISTEN` 覆盖了 config 的 `listen` | `status` 打印的是生效 URL；改 `wb2api.conf` 或 `config.json` 后 `restart` |
| `/healthz` 返回 503 | 账号池为空/全忙时的正常语义 | 不是 bug；`/v1/models` 401 也是未带 key 的正常响应 |
| 升级后配置丢了 | 动了 `app/` 或覆盖了 `wb2api.conf` | 升级只覆盖 `bin/wb2api`、`scripts/wb2api.sh`、`zoneinfo/`；conf 仅不存在时写入 |
| 面板一键更新后守护找不到进程 | 只匹配了 `$BIN` | `is_wb2api_proc` 同时匹配 `$APP_DIR/data/bin/wb2api` |
| 模拟器 App 全断网 | 系统全局代理指向未监听的 `127.0.0.1:8888` | 见第 5 节「模拟器网络」清除 |
