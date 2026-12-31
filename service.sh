#!/system/bin/sh
# ClashCore 开机启动守护
case "$0" in
  */*) MODDIR=${0%/*} ;;
  *) MODDIR=/data/adb/modules/clashcore ;;
esac
CTL="$MODDIR/scripts/ctl.sh"
[ -f "$CTL" ] || exit 0
until [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ]; do sleep 2; done
sleep 3
if command -v setsid >/dev/null 2>&1; then
  setsid sh "$CTL" daemon >/dev/null 2>&1 < /dev/null &
else
  sh "$CTL" daemon >/dev/null 2>&1 < /dev/null &
fi
exit 0
