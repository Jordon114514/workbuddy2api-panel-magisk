#!/system/bin/sh
# WorkBuddy2API Panel for Magisk — 服务控制脚本
#
# 用法:
#   sh /data/adb/wb2api/scripts/wb2api.sh <命令>
#   boot      开机流程（service.sh 调用）：等开机完成 → 进入守护循环
#   watch     守护循环：wb2api 退出后自动拉起
#   start     启动守护并拉起 wb2api
#   stop      停止 wb2api 与守护进程
#   restart   重启
#   status    查看运行状态、面板地址、密钥
#   action    模块「操作」按钮：必要时启动，然后打开面板（并打印密钥）
#   url       只打印面板地址    key 只打印 api_key    logs [行数] 查看日志
#
# 本模块是 workbuddy2api-panel（https://github.com/yreidev/workbuddy2api-panel）的非官方 Magisk 封装。
# SPDX-License-Identifier: AGPL-3.0-only

WB_DIR=${WB_DIR:-/data/adb/wb2api}
MODDIR=${MODDIR:-/data/adb/modules/workbuddy2api-panel}
APP_DIR="$WB_DIR/app"
BIN="$WB_DIR/bin/wb2api"
OVERRIDE_BIN="$APP_DIR/data/bin/wb2api"
CFG="$APP_DIR/data/config.json"
CONF="$WB_DIR/wb2api.conf"
LOG_DIR="$WB_DIR/logs"
LOG="$LOG_DIR/wb2api.log"
WLOG="$LOG_DIR/watchdog.log"
RUN_DIR="$WB_DIR/run"
PIDFILE="$RUN_DIR/wb2api.pid"
WATCH_PIDFILE="$RUN_DIR/watchdog.pid"
SELF="$WB_DIR/scripts/wb2api.sh"
LOCK_DIR="$RUN_DIR/watch.lock"

# 先补齐 PATH：部分模块管理器执行 service.sh 时环境很精简
export PATH="/system/bin:/system/xbin:/vendor/bin:/data/adb/ksu/bin:/data/adb/magisk:${PATH:-/system/bin}"

DEFAULT_DNS="223.5.5.5,119.29.29.29"
DEFAULT_WATCH_INTERVAL=10
LOG_MAX_BYTES=1048576

pid=""
wpid=""
URL=""
ENABLED=1
LISTEN=
DNS_SERVERS=
PROXY=
WATCH_INTERVAL=10
EXTRA_ENV=

detect_locale() {
  _loc=$(getprop persist.sys.locale 2>/dev/null)
  [ -z "$_loc" ] && _loc=$(getprop ro.product.locale 2>/dev/null)
  # 开机早期或精简系统可能取不到 locale，按中文默认（与安装脚本一致）
  [ -z "$_loc" ] && _loc="zh"
  case "$_loc" in
    zh*|*zh*) LANG_ZH=1 ;;
    *)        LANG_ZH=0 ;;
  esac
}
detect_locale

log_l() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') [wb2api] $*" >> "$WLOG" 2>/dev/null
}

reload_conf() {
  detect_locale
  ENABLED=1
  LISTEN=
  DNS_SERVERS="$DEFAULT_DNS"
  PROXY=
  WATCH_INTERVAL="$DEFAULT_WATCH_INTERVAL"
  EXTRA_ENV=
  [ -f "$CONF" ] && . "$CONF" 2>/dev/null
  [ -z "$WATCH_INTERVAL" ] && WATCH_INTERVAL="$DEFAULT_WATCH_INTERVAL"
  # 设为 - 表示不使用自定义 DNS（改走系统解析器）
  [ "$DNS_SERVERS" = "-" ] && DNS_SERVERS=
  # 留空视为使用默认 DNS（Android 没有 /etc/resolv.conf）
  [ -z "$DNS_SERVERS" ] && DNS_SERVERS="$DEFAULT_DNS"
  return 0
}

proc_cmdline() {
  # 注意：不要写成 tr ... < /proc/pid/cmdline。Android 的 toybox tr 在进程读取 cmdline
  # 期间退出（procfs 的该文件不会给 EOF）时会原地死循环；先经 cat 中转，cat 读出错即退出并关闭管道。
  cat "/proc/$1/cmdline" 2>/dev/null | tr '\0' ' '
}

is_wb2api_proc() {
  [ -n "$1" ] || return 1
  _pcmd=$(proc_cmdline "$1") || return 1
  case "$_pcmd" in
    "$BIN"|"$BIN "*|"$OVERRIDE_BIN"|"$OVERRIDE_BIN "*) return 0 ;;
  esac
  return 1
}

is_running() {
  pid=""
  if [ -f "$PIDFILE" ]; then
    _rp=$(cat "$PIDFILE" 2>/dev/null)
    if [ -n "$_rp" ] && is_wb2api_proc "$_rp"; then
      pid="$_rp"
      return 0
    fi
  fi
  for _rd in /proc/[0-9]*; do
    _rp=${_rd#/proc/}
    if is_wb2api_proc "$_rp"; then
      pid="$_rp"
      echo "$pid" > "$PIDFILE" 2>/dev/null
      return 0
    fi
  done
  return 1
}

is_watch_proc() {
  [ -n "$1" ] || return 1
  _wcmd=$(proc_cmdline "$1") || return 1
  # service.sh 用 exec 进入 boot，进程 cmdline 里是 boot 而不是 watch，两者都算守护
  case "$_wcmd" in
    *wb2api.sh*watch*|*wb2api.sh*boot*) return 0 ;;
  esac
  return 1
}

watchdog_pid() {
  wpid=""
  if [ -f "$WATCH_PIDFILE" ]; then
    _wp=$(cat "$WATCH_PIDFILE" 2>/dev/null)
    if [ -n "$_wp" ] && is_watch_proc "$_wp"; then
      wpid="$_wp"
      return 0
    fi
  fi
  for _wd in /proc/[0-9]*; do
    _wp=${_wd#/proc/}
    [ "$_wp" = "$$" ] && continue
    if is_watch_proc "$_wp"; then
      wpid="$_wp"
      echo "$wpid" > "$WATCH_PIDFILE" 2>/dev/null
      return 0
    fi
  done
  rm -f "$WATCH_PIDFILE" 2>/dev/null
  return 1
}

ensure_layout() {
  mkdir -p "$APP_DIR/auths" "$APP_DIR/data/qoder-umid/sdk" "$APP_DIR/data/bin" "$LOG_DIR" "$RUN_DIR" 2>/dev/null
  chmod 0700 "$APP_DIR/auths" "$APP_DIR/data" "$APP_DIR/data/qoder-umid/sdk" 2>/dev/null
  # 官方 Qoder UMID SDK 读取 $HOME/.config/.locale_cfg，软链到 data/ 持久化
  if [ ! -e "$APP_DIR/.config" ] && [ ! -L "$APP_DIR/.config" ]; then
    ln -s "$APP_DIR/data/qoder-umid/sdk" "$APP_DIR/.config" 2>/dev/null
  fi
  return 0
}

get_listen() {
  _gl=""
  if [ -n "$LISTEN" ]; then
    _gl="$LISTEN"
  elif [ -f "$CFG" ]; then
    _gl=$(sed -n 's/^[[:space:]]*"listen"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" 2>/dev/null | head -n 1)
  fi
  [ -z "$_gl" ] && _gl=":7863"
  echo "$_gl"
}

resolve_url() {
  _hp=$(get_listen)
  case "$_hp" in
    :*)   _host="127.0.0.1"; _port="${_hp#:}" ;;
    *:*)  _host="${_hp%:*}"; _port="${_hp##*:}" ;;
    *)    _host="127.0.0.1"; _port="$_hp" ;;
  esac
  case "$_host" in
    ""|0.0.0.0|"::"|"[::]") _host="127.0.0.1" ;;
  esac
  URL="http://$_host:$_port"
  PORT="$_port"
}

get_key() {
  [ -f "$CFG" ] || return 1
  _k=$(sed -n 's/^[[:space:]]*"api_key"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CFG" 2>/dev/null | head -n 1)
  [ -n "$_k" ] || return 1
  printf '%s\n' "$_k"
}

rotate_log() {
  _sz=0
  [ -f "$LOG" ] && _sz=$(wc -c < "$LOG" 2>/dev/null | tr -d ' ')
  case "$_sz" in ''|*[!0-9]*) _sz=0 ;; esac
  [ "$_sz" -ge "$LOG_MAX_BYTES" ] && mv -f "$LOG" "$LOG.old" 2>/dev/null
  _wsz=0
  [ -f "$WLOG" ] && _wsz=$(wc -c < "$WLOG" 2>/dev/null | tr -d ' ')
  case "$_wsz" in ''|*[!0-9]*) _wsz=0 ;; esac
  [ "$_wsz" -ge "$LOG_MAX_BYTES" ] && mv -f "$WLOG" "$WLOG.old" 2>/dev/null
  return 0
}

set_desc() {
  _new="$1"
  _prop="$MODDIR/module.prop"
  [ -f "$_prop" ] || return 0
  _cur=$(grep '^description=' "$_prop" 2>/dev/null | head -n 1)
  [ "$_cur" = "description=$_new" ] && return 0
  _tmp="$RUN_DIR/module.prop.tmp"
  mkdir -p "$RUN_DIR" 2>/dev/null
  : > "$_tmp" 2>/dev/null || return 1
  while IFS= read -r _line || [ -n "$_line" ]; do
    case "$_line" in
      description=*) printf 'description=%s\n' "$_new" >> "$_tmp" ;;
      *)             printf '%s\n' "$_line" >> "$_tmp" ;;
    esac
  done < "$_prop"
  grep -q '^description=' "$_tmp" 2>/dev/null || printf 'description=%s\n' "$_new" >> "$_tmp"
  cat "$_tmp" > "$_prop" 2>/dev/null
  rm -f "$_tmp" 2>/dev/null
  return 0
}

update_desc() {
  if [ "$ENABLED" = "0" ]; then
    if [ "$LANG_ZH" = 1 ]; then
      set_desc "WorkBuddy2API Panel 已禁用（wb2api.conf 中 ENABLED=0）"
    else
      set_desc "WorkBuddy2API Panel disabled (ENABLED=0 in wb2api.conf)"
    fi
  elif is_running; then
    resolve_url
    _ver=$(cat "$RUN_DIR/version" 2>/dev/null)
    [ -n "$_ver" ] && _ver=" v$_ver"
    if [ "$LANG_ZH" = 1 ]; then
      set_desc "WorkBuddy2API Panel 运行中$_ver · $URL · PID $pid · 点「操作」打开面板"
    else
      set_desc "WorkBuddy2API Panel running$_ver · $URL · PID $pid · tap Action to open"
    fi
  else
    if [ "$LANG_ZH" = 1 ]; then
      set_desc "WorkBuddy2API Panel 已停止 · 查看 $WLOG"
    else
      set_desc "WorkBuddy2API Panel stopped · see $WLOG"
    fi
  fi
}

start_service() {
  reload_conf
  if [ "$ENABLED" = "0" ]; then
    log_l "ENABLED=0，跳过启动"
    return 1
  fi
  if is_running; then
    return 0
  fi
  if [ ! -x "$BIN" ]; then
    log_l "找不到可执行文件：$BIN"
    return 1
  fi
  ensure_layout
  _ver=$("$BIN" -version 2>/dev/null)
  [ -n "$_ver" ] && echo "$_ver" > "$RUN_DIR/version" 2>/dev/null
  log_l "启动 wb2api（listen=${LISTEN:-config.json} dns=${DNS_SERVERS:-system}）"
  # 所有环境变量只在启动 wb2api 的子 shell 里设置，避免污染守护进程自己的 TZ/HOME 等
  # 子 shell 里 exec，使 $! 就是 wb2api 本身；忽略 HUP 防止父进程退出时被带走
  (
    trap '' HUP
    export HOME="$APP_DIR"
    # Android 没有 /usr/share/zoneinfo，Go(initLocal) 只认 TZ=绝对路径 的 TZif 文件：
    # 把随模块附带的 zoneinfo 目录给 ZONEINFO，并让 TZ 指向对应时区文件
    [ -d "$WB_DIR/zoneinfo" ] && export ZONEINFO="$WB_DIR/zoneinfo"
    _tz=$(getprop persist.sys.timezone 2>/dev/null)
    if [ -n "$_tz" ]; then
      if [ -f "$WB_DIR/zoneinfo/$_tz" ]; then
        export TZ="$WB_DIR/zoneinfo/$_tz"
      else
        export TZ="$_tz"
      fi
    fi
    export PATH="/system/bin:/system/xbin:/vendor/bin:${PATH:-/system/bin}"
    [ -n "$LISTEN" ] && export WB2A_LISTEN="$LISTEN"
    [ -n "$DNS_SERVERS" ] && export WB2A_DNS="$DNS_SERVERS"
    if [ -n "$PROXY" ]; then
      export HTTPS_PROXY="$PROXY" HTTP_PROXY="$PROXY" ALL_PROXY="$PROXY"
      export https_proxy="$PROXY" http_proxy="$PROXY" all_proxy="$PROXY"
    fi
    [ -n "$EXTRA_ENV" ] && eval "export $EXTRA_ENV" 2>/dev/null
    ulimit -n 65535 2>/dev/null
    cd "$APP_DIR" 2>/dev/null || exit 1
    exec "$BIN" -config "$CFG"
  ) >> "$LOG" 2>&1 < /dev/null &
  echo "$!" > "$PIDFILE" 2>/dev/null
  sleep 1
  if is_running; then
    log_l "wb2api 启动成功（PID $pid）"
    return 0
  fi
  log_l "wb2api 启动失败，最近日志："
  tail -n 20 "$LOG" >> "$WLOG" 2>/dev/null
  return 1
}

stop_wb2api() {
  if is_running; then
    kill -TERM "$pid" 2>/dev/null
    _si=0
    while is_running && [ "$_si" -lt 15 ]; do
      sleep 1
      _si=$((_si + 1))
    done
    if is_running; then
      kill -KILL "$pid" 2>/dev/null
      sleep 1
    fi
  fi
  # 兜底：清理没有记录在 pid 文件里的残留进程
  for _sd in /proc/[0-9]*; do
    _sp=${_sd#/proc/}
    [ "$_sp" = "$$" ] && continue
    if is_wb2api_proc "$_sp"; then
      kill -KILL "$_sp" 2>/dev/null
    fi
  done
  rm -f "$PIDFILE" 2>/dev/null
  return 0
}

stop_watchdog() {
  if watchdog_pid; then
    kill -TERM "$wpid" 2>/dev/null
    sleep 1
    if is_watch_proc "$wpid"; then
      kill -KILL "$wpid" 2>/dev/null
    fi
  fi
  for _sd in /proc/[0-9]*; do
    _sp=${_sd#/proc/}
    [ "$_sp" = "$$" ] && continue
    if is_watch_proc "$_sp"; then
      kill -KILL "$_sp" 2>/dev/null
    fi
  done
  rm -f "$WATCH_PIDFILE" 2>/dev/null
  rm -rf "$LOCK_DIR" 2>/dev/null
  return 0
}

start_watchdog() {
  if watchdog_pid; then
    return 0
  fi
  log_l "启动守护进程"
  ( trap '' HUP; exec sh "$SELF" watch ) >> "$WLOG" 2>&1 < /dev/null &
  sleep 1
  watchdog_pid
}

# 单实例守护：mkdir 是原子操作，即使模块管理器把 service 阶段触发两次也只会有一个守护
acquire_watch_lock() {
  mkdir -p "$RUN_DIR" 2>/dev/null
  if mkdir "$LOCK_DIR" 2>/dev/null; then
    echo "$$" > "$WATCH_PIDFILE" 2>/dev/null
    return 0
  fi
  # 锁已存在：看看持有者是否还活着（刚抢到锁的进程可能还没写 pid 文件，等 1 秒再看）
  _old=$(cat "$WATCH_PIDFILE" 2>/dev/null)
  [ -z "$_old" ] && { sleep 1; _old=$(cat "$WATCH_PIDFILE" 2>/dev/null); }
  if [ -n "$_old" ] && [ "$_old" != "$$" ] && is_watch_proc "$_old"; then
    return 1
  fi
  # 陈旧锁（持有进程已不在，如被 kill -9）：清掉后重试一次
  rm -rf "$LOCK_DIR" 2>/dev/null
  if mkdir "$LOCK_DIR" 2>/dev/null; then
    echo "$$" > "$WATCH_PIDFILE" 2>/dev/null
    return 0
  fi
  return 1
}

release_watch_lock() {
  rm -f "$WATCH_PIDFILE" 2>/dev/null
  rm -rf "$LOCK_DIR" 2>/dev/null
}

watch_loop() {
  if ! acquire_watch_lock; then
    log_l "已有守护进程在运行，本次启动退出（PID $$）"
    exit 0
  fi
  trap '' HUP
  trap 'rm -f "$WATCH_PIDFILE" 2>/dev/null; rm -rf "$LOCK_DIR" 2>/dev/null; exit 0' TERM INT
  reload_conf
  log_l "守护进程已启动（PID $$）"
  while :; do
    if [ -f "$MODDIR/disable" ]; then
      log_l "模块已禁用，守护退出"
      break
    fi
    if [ -f "$MODDIR/remove" ]; then
      log_l "模块已标记卸载，守护退出"
      break
    fi
    reload_conf
    if [ "$ENABLED" = "0" ]; then
      if is_running; then
        log_l "ENABLED=0，停止 wb2api"
        stop_wb2api
      fi
      update_desc
    elif is_running; then
      update_desc
    else
      rotate_log
      ensure_layout
      start_service
      update_desc
    fi
    sleep "$WATCH_INTERVAL"
  done
  release_watch_lock
}

cmd_boot() {
  _bi=0
  while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ "$_bi" -lt 120 ]; do
    sleep 1
    _bi=$((_bi + 1))
  done
  watch_loop
}

cmd_status() {
  reload_conf
  resolve_url
  if is_running; then
    if [ "$LANG_ZH" = 1 ]; then echo "● 运行中  PID $pid"; else echo "● Running  PID $pid"; fi
    echo "  面板: $URL/panel/"
    _sk=$(get_key) && echo "  密钥: $_sk"
    _sv=$(cat "$RUN_DIR/version" 2>/dev/null)
    [ -n "$_sv" ] && echo "  版本: wb2api $_sv"
  else
    if [ "$LANG_ZH" = 1 ]; then echo "○ 未运行"; else echo "○ Stopped"; fi
    echo "  日志: $LOG"
  fi
  if watchdog_pid; then
    if [ "$LANG_ZH" = 1 ]; then echo "  守护: 运行中 (PID $wpid)"; else echo "  watchdog: running (PID $wpid)"; fi
  else
    if [ "$LANG_ZH" = 1 ]; then echo "  守护: 未运行"; else echo "  watchdog: stopped"; fi
  fi
  return 0
}

cmd_start() {
  reload_conf
  if [ "$ENABLED" = "0" ]; then
    echo "wb2api 已在 $CONF 中禁用（ENABLED=0）"
    return 1
  fi
  start_watchdog
  _si=0
  while ! is_running && [ "$_si" -lt 10 ]; do
    sleep 1
    _si=$((_si + 1))
  done
  cmd_status
  is_running
}

cmd_stop() {
  stop_watchdog
  stop_wb2api
  reload_conf
  update_desc
  is_running && return 1
  echo "wb2api 已停止"
  return 0
}

cmd_restart() {
  stop_watchdog
  stop_wb2api
  sleep 1
  cmd_start
}

cmd_action() {
  reload_conf
  if [ "$ENABLED" = "0" ]; then
    echo "wb2api 已在 $CONF 中禁用（ENABLED=0）"
    return 1
  fi
  if ! is_running; then
    echo "wb2api 未运行，正在启动…"
    start_watchdog
    _ai=0
    while ! is_running && [ "$_ai" -lt 10 ]; do
      sleep 1
      _ai=$((_ai + 1))
    done
  fi
  resolve_url
  if is_running; then
    echo "面板地址: $URL/panel/"
    _ak=$(get_key) && echo "登录密钥: $_ak"
    echo "正在打开浏览器…"
    am start -a android.intent.action.VIEW -d "$URL/panel/" >/dev/null 2>&1 \
      || echo "无法自动打开浏览器，请手动访问上面的地址"
    return 0
  fi
  echo "wb2api 启动失败，最近日志："
  tail -n 30 "$LOG" 2>/dev/null
  return 1
}

cmd_logs() {
  _ln="${1:-40}"
  if [ -f "$LOG" ]; then
    tail -n "$_ln" "$LOG"
  else
    echo "还没有日志：$LOG"
  fi
  if [ -f "$WLOG" ]; then
    echo "--- 守护日志 $WLOG ---"
    tail -n 15 "$WLOG"
  fi
  return 0
}

usage() {
  echo "用法: sh $SELF <boot|watch|start|stop|restart|status|action|url|key|logs>"
}

case "$1" in
  boot)    cmd_boot ;;
  watch)   watch_loop ;;
  start)   cmd_start ;;
  stop)    cmd_stop ;;
  restart) cmd_restart ;;
  status)  cmd_status ;;
  action)  cmd_action ;;
  url)     reload_conf; resolve_url; echo "$URL/panel/" ;;
  key)     get_key ;;
  logs)    cmd_logs "${2:-40}" ;;
  *)       usage ;;
esac
