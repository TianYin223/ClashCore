#!/system/bin/sh
# KernelSU/SukiSU module action: toggle ClashCore without opening WebUI.
MODDIR=${0%/*}
CTL="$MODDIR/scripts/ctl.sh"
[ -f "$CTL" ] || exit 1
enabled=$(cat /data/adb/clash/state/enabled 2>/dev/null || echo 0)
if [ "$enabled" = "1" ]; then
  sh "$CTL" enable 0 >/dev/null 2>&1
  echo "ClashCore: OFF"
else
  sh "$CTL" enable 1 >/dev/null 2>&1
  echo "ClashCore: ON"
fi
