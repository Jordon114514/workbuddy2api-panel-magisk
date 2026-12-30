#!/system/bin/sh
# WorkBuddy2API Panel for Magisk — 安装脚本
# 模块结构参考 liuzq2002/Adguard-Home-For-Magisk-Mod：
#   /data/adb/modules/workbuddy2api-panel   模块本体（module.prop / service.sh / action.sh / uninstall.sh）
#   /data/adb/wb2api                         持久化数据区
#     ├─ bin/wb2api                          主程序（由本模块分发）
#     ├─ scripts/wb2api.sh                   服务控制脚本（start/stop/restart/status/action…）
#     ├─ wb2api.conf                         模块配置（升级保留）
#     ├─ app/                                运行目录（HOME）
#     │   ├─ auths/                          账号凭据（面板添加账号后生成）
#     │   ├─ data/config.json                面板与网关配置（api_key 在此，首次启动自动生成）
#     │   ├─ data/bin/                       面板「一键更新」装的新版 wb2api
#     │   └─ .config -> data/qoder-umid/sdk  Qoder UMID SDK 状态软链
#     ├─ logs/                               运行日志
#     ├─ run/                                pid 文件
#     └─ backup/                             升级前备份
SKIPUNZIP=1

# ---------- 多语言 ----------
locale=$(getprop persist.sys.locale 2>/dev/null)
[ -z "$locale" ] && locale="zh"
case "$locale" in
  zh*|*zh*) language=zh ;;
  *)        language=en ;;
esac
ui_print "- locale: $locale"
i18n_print() {
  if [ "$language" = "zh" ]; then
    ui_print "$2"
  else
    ui_print "$1"
  fi
}

if ! command -v abort >/dev/null 2>&1; then
  abort() {
    ui_print "$1"
    exit 1
  }
fi

WB_DIR=/data/adb/wb2api
APP_DIR="$WB_DIR/app"
BIN_DIR="$WB_DIR/bin"
SCR_DIR="$WB_DIR/scripts"
LOG_DIR="$WB_DIR/logs"
RUN_DIR="$WB_DIR/run"
BACKUP_DIR="$WB_DIR/backup"
CONF="$WB_DIR/wb2api.conf"

[ -z "$MODPATH" ] && MODPATH="${0%/*}"
[ -z "$TMPDIR" ] && TMPDIR="/dev/tmp"
mkdir -p "$TMPDIR" 2>/dev/null

# ---------- 架构检测 ----------
abi=$(getprop ro.product.cpu.abi 2>/dev/null)
arch_key=""
case "$ARCH" in
  arm64|aarch64)          arch_key=arm64 ;;
  arm|armv7l|armv8l|armeabi-v7a|armeabi) arch_key=arm ;;
  x86)                    arch_key=x86 ;;
  x64|x86_64|amd64)       arch_key=x86_64 ;;
esac
if [ -z "$arch_key" ]; then
  case "$abi" in
    arm64*)                arch_key=arm64 ;;
    armeabi-v7a|armeabi)   arch_key=arm ;;
    x86_64)                arch_key=x86_64 ;;
    x86)                   arch_key=x86 ;;
  esac
fi
if [ -z "$arch_key" ]; then
  _um=$(uname -m 2>/dev/null)
  case "$_um" in
    aarch64|arm64)         arch_key=arm64 ;;
    armv7l|armv8l)         arch_key=arm ;;
    x86_64)                arch_key=x86_64 ;;
    i686|i386)             arch_key=x86 ;;
  esac
fi
case "$arch_key" in
  arm64)  bin_arch=arm64-v8a ;;
  arm)    bin_arch=armeabi-v7a ;;
  x86)    bin_arch=x86 ;;
  x86_64) bin_arch=x86_64 ;;
  *)      bin_arch="" ;;
esac
i18n_print "- Detected architecture: $arch_key ($bin_arch)" "- 检测到架构：$arch_key（$bin_arch）"

if [ -z "$bin_arch" ] || ! unzip -l "$ZIPFILE" "bin/$bin_arch/wb2api" 2>/dev/null | grep -q "bin/$bin_arch/wb2api"; then
  i18n_print "- This CPU is not supported by the package (arm64-v8a and x86_64 are provided)." \
             "- 安装包里没有该 CPU 架构的 wb2api（仅提供 arm64-v8a 与 x86_64，armeabi-v7a 需自行编译）。"
  abort "Unsupported architecture: ${arch_key:-unknown} / ${abi:-unknown}"
fi

# ---------- 停止旧进程 ----------
stop_old() {
  _n=0
  while [ "$_n" -lt 5 ]; do
    _found=0
    for _d in /proc/[0-9]*; do
      _p=${_d#/proc/}
      # 先 cat 再 tr：toybox tr 直接读正在退出的进程的 /proc/pid/cmdline 会死循环
      _c=$(cat "/proc/$_p/cmdline" 2>/dev/null | tr '\0' ' ')
      case "$_c" in
        *"/data/adb/wb2api"*)
          kill -9 "$_p" 2>/dev/null
          _found=1
          ;;
      esac
    done
    [ "$_found" = 0 ] && break
    _n=$((_n + 1))
    sleep 1
  done
}

if [ -d "$WB_DIR" ]; then
  i18n_print "- Stopping running wb2api processes" "- 正在停止运行中的 wb2api 及守护进程"
  stop_old
  i18n_print "- Backing up configuration" "- 正在备份配置"
  mkdir -p "$BACKUP_DIR"
  [ -f "$CONF" ] && cp -f "$CONF" "$BACKUP_DIR/wb2api.conf"
  [ -f "$APP_DIR/data/config.json" ] && cp -f "$APP_DIR/data/config.json" "$BACKUP_DIR/config.json"
fi

# ---------- 解压模块文件 ----------
i18n_print "- Extracting module files" "- 正在解压模块文件"
unzip -o "$ZIPFILE" module.prop service.sh action.sh uninstall.sh -d "$MODPATH" >/dev/null 2>&1
unzip -o "$ZIPFILE" "scripts/*" -d "$MODPATH" >/dev/null 2>&1
unzip -o "$ZIPFILE" "docs/*" -d "$MODPATH" >/dev/null 2>&1
unzip -o "$ZIPFILE" README.md -d "$MODPATH" >/dev/null 2>&1

# ---------- 数据目录 ----------
i18n_print "- Preparing data directory" "- 正在准备数据目录"
mkdir -p "$BIN_DIR" "$SCR_DIR" "$LOG_DIR" "$RUN_DIR" "$BACKUP_DIR" \
         "$APP_DIR/auths" "$APP_DIR/data/qoder-umid/sdk" "$APP_DIR/data/bin"

# 控制脚本（每次安装都覆盖为最新版）
unzip -o "$ZIPFILE" "scripts/wb2api.sh" -d "$WB_DIR" >/dev/null 2>&1

# 时区数据：Android 没有 /usr/share/zoneinfo，Go 解析 TZ=Asia/Shanghai 会失败回落 UTC，
# 随模块附带一份 zoneinfo 目录（TZ 指向绝对路径文件，ZONEINFO 指向目录）
rm -rf "$WB_DIR/zoneinfo"
unzip -o "$ZIPFILE" "zoneinfo/*" -d "$WB_DIR" >/dev/null 2>&1

# 模块配置：仅首次安装写入，升级保留用户配置
if [ ! -f "$CONF" ]; then
  unzip -o "$ZIPFILE" "scripts/wb2api.conf" -d "$TMPDIR" >/dev/null 2>&1
  if [ -f "$TMPDIR/scripts/wb2api.conf" ]; then
    cp -f "$TMPDIR/scripts/wb2api.conf" "$CONF"
  else
    i18n_print "- Warning: default wb2api.conf missing in package" "- 警告：安装包内缺少默认 wb2api.conf"
  fi
fi

# 上游许可证与声明随程序一起保留
if [ -d "$MODPATH/docs" ]; then
  cp -f "$MODPATH/docs/"* "$APP_DIR/" 2>/dev/null
fi
[ -f "$MODPATH/README.md" ] && cp -f "$MODPATH/README.md" "$APP_DIR/README.magisk-module.md" 2>/dev/null

# ---------- 安装 wb2api ----------
i18n_print "- Extracting wb2api ($bin_arch)" "- 正在解压 wb2api（$bin_arch）"
rm -rf "$TMPDIR/bin" 2>/dev/null
unzip -o "$ZIPFILE" "bin/$bin_arch/wb2api" -d "$TMPDIR" >/dev/null 2>&1
if [ ! -f "$TMPDIR/bin/$bin_arch/wb2api" ]; then
  abort "wb2api binary is missing in package for $bin_arch"
fi
cp -f "$TMPDIR/bin/$bin_arch/wb2api" "$BIN_DIR/wb2api.new" || abort "Failed to copy wb2api binary"
chmod 0755 "$BIN_DIR/wb2api.new"
mv -f "$BIN_DIR/wb2api.new" "$BIN_DIR/wb2api" || abort "Failed to install wb2api binary"

# ---------- Qoder UMID SDK 状态软链 ----------
if [ -e "$APP_DIR/.config" ] && [ ! -L "$APP_DIR/.config" ]; then
  i18n_print "- Warning: $APP_DIR/.config exists and is not a symlink, left untouched" \
             "- 警告：$APP_DIR/.config 已存在且不是软链，保持原样"
else
  ln -sfn "$APP_DIR/data/qoder-umid/sdk" "$APP_DIR/.config"
fi

# ---------- 权限 ----------
i18n_print "- Setting permissions" "- 正在设置权限"
chmod 0700 "$WB_DIR" "$BIN_DIR" "$SCR_DIR" "$LOG_DIR" "$RUN_DIR" "$BACKUP_DIR" \
          "$APP_DIR" "$APP_DIR/auths" "$APP_DIR/data" "$APP_DIR/data/qoder-umid/sdk" 2>/dev/null
chmod 0755 "$BIN_DIR/wb2api" 2>/dev/null
[ -f "$SCR_DIR/wb2api.sh" ] && chmod 0755 "$SCR_DIR/wb2api.sh" 2>/dev/null
[ -f "$CONF" ] && chmod 0600 "$CONF" 2>/dev/null
[ -d "$WB_DIR/zoneinfo" ] && chmod -R a+rX "$WB_DIR/zoneinfo" 2>/dev/null
chown -R 0:0 "$WB_DIR" 2>/dev/null

for _f in module.prop README.md scripts/wb2api.sh scripts/wb2api.conf; do
  [ -f "$MODPATH/$_f" ] && chmod 0644 "$MODPATH/$_f" 2>/dev/null
done
for _f in service.sh action.sh uninstall.sh; do
  [ -f "$MODPATH/$_f" ] && chmod 0755 "$MODPATH/$_f" 2>/dev/null
done

# ---------- 更新模块描述 ----------
if [ -f "$MODPATH/module.prop" ]; then
  if [ "$language" = "zh" ]; then
    desc_new="WorkBuddy2API Panel 已安装，等待重启（重启后点「操作」打开面板）"
  else
    desc_new="WorkBuddy2API Panel installed, reboot to start (tap Action to open panel)"
  fi
  _tmp="$MODPATH/module.prop.tmp"
  : > "$_tmp"
  while IFS= read -r _line || [ -n "$_line" ]; do
    case "$_line" in
      description=*) printf 'description=%s\n' "$desc_new" >> "$_tmp" ;;
      *)             printf '%s\n' "$_line" >> "$_tmp" ;;
    esac
  done < "$MODPATH/module.prop"
  cp -f "$_tmp" "$MODPATH/module.prop"
  rm -f "$_tmp"
  chmod 0644 "$MODPATH/module.prop" 2>/dev/null
fi

i18n_print "- Installation complete. Reboot device to start wb2api." "- 安装完成，请重启设备以启动 wb2api。"
ui_print "- 重启后在模块页点「操作 / Action」即可打开面板（会显示面板地址与登录密钥）。"
ui_print "- 命令行：sh $SCR_DIR/wb2api.sh status|key|restart|logs"
ui_print "- 配置文件：$CONF；面板配置：$APP_DIR/data/config.json"
