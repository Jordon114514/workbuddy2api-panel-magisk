#!/system/bin/sh
# WorkBuddy2API Panel for Magisk — 卸载脚本
# 停止守护与 wb2api，并删除 /data/adb/wb2api（含账号凭据、配置与日志）
WB_DIR=/data/adb/wb2api
CTL="$WB_DIR/scripts/wb2api.sh"

[ -f "$CTL" ] && sh "$CTL" stop >/dev/null 2>&1

# 兜底：清理仍在运行的残留进程（守护脚本、wb2api、面板一键更新后的 data/bin/wb2api、Qoder SDK 子进程）
_i=0
while [ "$_i" -lt 5 ]; do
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
  _i=$((_i + 1))
  sleep 1
done

rm -rf "$WB_DIR"
