#!/system/bin/sh
# WorkBuddy2API Panel for Magisk — 模块「操作」按钮
MODDIR=${0%/*}
WB_DIR=/data/adb/wb2api
CTL="$WB_DIR/scripts/wb2api.sh"

if [ ! -f "$CTL" ]; then
  echo "未找到 $CTL，请重新刷入模块。"
  exit 1
fi

export MODDIR WB_DIR
exec sh "$CTL" action
