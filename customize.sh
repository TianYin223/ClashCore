#!/system/bin/sh
# ClashCore 安装脚本
[ -n "${MODPATH:-}" ] || MODPATH="$PWD"
for f in bin/mihomo scripts/ctl.sh service.sh action.sh; do
  [ -f "$MODPATH/$f" ] && chmod 755 "$MODPATH/$f"
done
[ -f "$MODPATH/webroot/index.html" ] && chmod 644 "$MODPATH/webroot/index.html"
