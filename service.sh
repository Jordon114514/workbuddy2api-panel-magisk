#!/system/bin/sh
# WorkBuddy2API Panel for Magisk — 开机启动
MODDIR=${0%/*}
WB_DIR=/data/adb/wb2api
CTL="$WB_DIR/scripts/wb2api.sh"

# 模块已禁用 / 已标记卸载时不启动
[ -f "$MODDIR/disable" ] && exit 0
[ -f "$MODDIR/remove" ] && exit 0
[ -f "$CTL" ] || exit 0

export MODDIR WB_DIR
exec sh "$CTL" boot
