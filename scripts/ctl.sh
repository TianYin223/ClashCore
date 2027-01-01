#!/system/bin/sh
# ClashCore – system-level mihomo control
# 状态/配置都在 /data/adb/clash 下，本脚本不占用 Clash App 的数据目录
set -u

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
MODDIR="${MODDIR:-$(cd "$SELF_DIR/.." 2>/dev/null && pwd)}"
DATA="${CLASH_DATA:-/data/adb/clash}"
STATE="$DATA/state"
SUBS="$DATA/subs"
RUN="$DATA/run"
LOGDIR="$DATA/log"
PROFDIR="$DATA/profiles"
LOG="$LOGDIR/mihomo.log"
CTLLOG="$LOGDIR/ctl.log"
LASTERR="$STATE/last_error"
BIN="$MODDIR/bin/mihomo"
CFG="$DATA/config.yaml"
PIDFILE="$RUN/mihomo.pid"
PORT=9090

export PATH="/data/adb/ksu/bin:/data/adb/magisk:$MODDIR/bin:/system/bin:/system/xbin:/vendor/bin:/product/bin:$PATH"

BB=""
for c in busybox /data/adb/ksu/bin/busybox /data/adb/magisk/busybox; do
  p=$(command -v "$c" 2>/dev/null || true)
  if [ -n "$p" ]; then BB="$p"; break; fi
done

log(){
  mkdir -p "$LOGDIR" 2>/dev/null
  printf '%s %s\n' "$(date '+%F %T' 2>/dev/null || echo now)" "$*" >> "$CTLLOG" 2>/dev/null
}

set_error(){
  mkdir -p "$STATE" 2>/dev/null
  printf '%s\n' "${1:-}" > "$LASTERR" 2>/dev/null
}

b64d(){
  [ -n "${1:-}" ] || return 0
  printf '%s' "$1" | base64 -d 2>/dev/null
}

yaml_q(){
  # 单引号 YAML 标量，内部单引号翻倍
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"
}

init_dirs(){
  mkdir -p "$STATE" "$SUBS" "$RUN" "$LOGDIR" 2>/dev/null
  mkdir -p "$DATA/backups" 2>/dev/null
  mkdir -p "$PROFDIR" 2>/dev/null
  chmod 700 "$DATA" "$STATE" "$SUBS" "$RUN" "$LOGDIR" "$DATA/backups" "$PROFDIR" 2>/dev/null
  [ -f "$STATE/apps.txt" ] || : > "$STATE/apps.txt"
  [ -f "$STATE/apps_direct.txt" ] || : > "$STATE/apps_direct.txt"
  [ -f "$STATE/app_policies.txt" ] || : > "$STATE/app_policies.txt"
  [ -f "$STATE/dns_servers" ] || : > "$STATE/dns_servers"
  [ -f "$STATE/sites.txt" ] || : > "$STATE/sites.txt"
  [ -f "$STATE/direct_sites.txt" ] || : > "$STATE/direct_sites.txt"
  [ -f "$STATE/enabled" ] || echo 0 > "$STATE/enabled"
  [ -f "$STATE/node" ] || : > "$STATE/node"
  [ -f "$STATE/current" ] || : > "$STATE/current"
  [ -f "$STATE/ipv6" ] || echo 0 > "$STATE/ipv6"
  [ -f "$STATE/auto_update_hours" ] || echo 24 > "$STATE/auto_update_hours"
  [ -f "$STATE/mode" ] || echo whitelist > "$STATE/mode"
  [ -f "$STATE/engine" ] || echo tun > "$STATE/engine"
  [ -f "$LASTERR" ] || : > "$LASTERR"
  if [ ! -s "$STATE/secret" ]; then
    (cat /proc/sys/kernel/random/uuid 2>/dev/null || date +%s) | sed 's/[^A-Za-z0-9-]//g' > "$STATE/secret"
  fi
}

download(){ # download <url> <out>
  url="$1"; out="$2"; tmp="$out.part"
  rm -f "$tmp"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --connect-timeout 15 --max-time 120 -A "ClashMetaForAndroid/2.11.0.Meta" -o "$tmp" "$url" 2>/dev/null
  elif command -v wget >/dev/null 2>&1; then
    wget -q -T 20 -O "$tmp" -U "ClashMetaForAndroid/2.11.0.Meta" "$url" 2>/dev/null
  elif [ -n "$BB" ]; then
    "$BB" wget -q -T 20 -O "$tmp" -U "ClashMetaForAndroid/2.11.0.Meta" "$url" 2>/dev/null
  else
    return 127
  fi
  rc=$?
  if [ $rc -ne 0 ] || [ ! -s "$tmp" ]; then rm -f "$tmp"; return 1; fi
  mv -f "$tmp" "$out"
}

proxies_block(){ # 输出订阅顶层 proxies: 块的正文（不含键行）
  [ -s "${1:-}" ] || return 0
  sed -n '/^proxies:/,$p' "$1" 2>/dev/null | sed '1d' | sed '/^[^[:space:]]/,$d'
}

name_of_line(){ # 从 "  - name: xxx" 或 "  - {name: xxx, ...}" 取节点名
  _l="$1"
  _n=$(printf '%s\n' "$_l" | sed -n 's/^[[:space:]]*-[[:space:]]*name:[[:space:]]*//p')
  if [ -z "$_n" ]; then
    _n=$(printf '%s\n' "$_l" | sed -n 's/^[[:space:]]*-[[:space:]]*{[[:space:]]*name:[[:space:]]*//p' | sed 's/[,}].*$//')
  fi
  printf '%s' "$_n" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | sed "s/^\"//; s/\"$//; s/^'//; s/'$//"
}

emit_server_rule(){ # $1 节点 server，生成直连排除规则，避免节点自身被 TUN 再次捕获
  _s=$(printf '%s' "$1" | sed 's/[[:space:]]*#.*$//' | sed 's/[[:space:]]//g' | sed "s/^['\"]//; s/['\"]$//; s/^\[//; s/\]$//")
  [ -n "$_s" ] || return 0
  case "$_s" in *[!A-Za-z0-9.:-]*) return 0 ;; esac
  if printf '%s' "$_s" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
    printf '  - IP-CIDR,%s/32,DIRECT,no-resolve\n' "$_s"
  elif case "$_s" in *:*) true ;; *) false ;; esac; then
    printf '  - IP-CIDR6,%s/128,DIRECT,no-resolve\n' "$_s"
  else
    printf '  - DOMAIN,%s,DIRECT\n' "$_s"
  fi
}

emit_subscription_servers(){ # 输出当前订阅所有节点 server 的直连排除规则
  _f="$1"
  [ -s "$_f" ] || return 0
  sed -n '/^proxies:/,$p' "$_f" 2>/dev/null \
    | sed -n 's/^    server:[[:space:]]*//p' \
    | while IFS= read -r _s || [ -n "$_s" ]; do emit_server_rule "$_s"; done
}

detect_interface(){ # 从 Android 每网络路由表找真正有默认路由的物理接口
  _iface=""
  if command -v ip >/dev/null 2>&1; then
    for _cand in wlan0 ccmni* eth* usb* rmnet_data*; do
      [ -d "/sys/class/net/$_cand" ] || continue
      _state=$(cat "/sys/class/net/$_cand/operstate" 2>/dev/null)
      [ "$_state" = "down" ] && continue
      if ip -4 route show table "$_cand" 2>/dev/null | grep -q '^default'; then
        _iface="$_cand"
        break
      fi
    done
    if [ -z "$_iface" ]; then
      _iface=$(ip route get 1.1.1.1 2>/dev/null | sed -n 's/.* dev \([^ ]*\).*/\1/p' | sed -n '1p')
    fi
  fi
  case "$_iface" in
    wlan*|rmnet_data*|ccmni*|eth*|usb*) printf '%s\n' "$_iface" ;;
    *) : ;;
  esac
}

profile_key(){ # WiFi 用 SSID 哈希区分，移动网络用接口名区分
  _iface=$(detect_interface)
  _ssid=""
  case "$_iface" in
    wlan*)
      _ssid=$(cmd wifi status 2>/dev/null | sed -n 's/.*Wifi is connected to "\(.*\)".*/\1/p' | head -n 1)
      ;;
  esac
  if [ -n "$_ssid" ]; then
    _sum=$(printf '%s' "$_ssid" | cksum 2>/dev/null | cut -d' ' -f 1)
    if [ -n "$_sum" ]; then printf 'wifi-%s\n' "$_sum"; return 0; fi
  fi
  [ -n "$_iface" ] && printf '%s\n' "$_iface"
}

tproxy_cleanup(){
  if command -v iptables >/dev/null 2>&1; then
    for ch in CLASHCORE_TCP CLASHCORE_DNS CLASHCORE_UDP; do
      iptables -t nat -D OUTPUT -j "$ch" 2>/dev/null || true
      iptables -t nat -F "$ch" 2>/dev/null || true
      iptables -t nat -X "$ch" 2>/dev/null || true
    done
    iptables -t mangle -D OUTPUT -j CLASHCORE_UDP 2>/dev/null || true
    iptables -t mangle -F CLASHCORE_UDP 2>/dev/null || true
    iptables -t mangle -X CLASHCORE_UDP 2>/dev/null || true
  fi
  if command -v ip6tables >/dev/null 2>&1; then
    ip6tables -t filter -D OUTPUT -j CLASHCORE_V6 2>/dev/null || true
    ip6tables -t filter -F CLASHCORE_V6 2>/dev/null || true
    ip6tables -t filter -X CLASHCORE_V6 2>/dev/null || true
  fi
  if command -v ip >/dev/null 2>&1; then
    while ip rule del fwmark 0x1/0x1 lookup 2025 pref 8800 2>/dev/null; do :; done
    ip route del local 0.0.0.0/0 dev lo table 2025 2>/dev/null || true
  fi
}

tproxy_uids(){
  _map="$RUN/uids.map"
  _out="$RUN/uids.list"
  : > "$_map"; : > "$_out"
  pm list packages -U --user 0 2>/dev/null | sed 's/^package://' | while IFS= read -r line; do
    pkg="${line%% *}"; uid="${line##*uid:}"
    case "$uid" in ''|*[!0-9]*) continue ;; esac
    printf '%s|%s\n' "$pkg" "$uid" >> "$_map"
  done
  if [ "$(cat "$STATE/mode" 2>/dev/null)" = "global" ]; then
    while IFS='|' read -r pkg uid; do
      case "$uid" in ''|*[!0-9]*) continue ;; esac
      [ "$uid" -ge 10000 ] 2>/dev/null || continue
      grep -Fxq "$pkg" "$STATE/apps_direct.txt" 2>/dev/null && continue
      printf '%s\n' "$uid" >> "$_out"
    done < "$_map"
  else
    while IFS= read -r pkg || [ -n "$pkg" ]; do
      [ -n "$pkg" ] || continue
      uid=$(grep -F "$pkg|" "$_map" 2>/dev/null | head -n 1 | cut -d'|' -f 2)
      [ -n "$uid" ] && printf '%s\n' "$uid" >> "$_out"
    done < "$STATE/apps.txt"
  fi
  sort -u "$_out" 2>/dev/null | grep -E '^[0-9]+$'
}

tproxy_setup(){
  tproxy_cleanup
  command -v iptables >/dev/null 2>&1 || return 1
  command -v ip >/dev/null 2>&1 || return 1
  uids=$(tproxy_uids)
  iptables -t nat -N CLASHCORE_TCP 2>/dev/null || return 1
  iptables -t nat -N CLASHCORE_DNS 2>/dev/null || return 1
  iptables -t nat -N CLASHCORE_UDP 2>/dev/null || return 1
  # TCP：仅接管勾选应用
  for uid in $uids; do
    iptables -t nat -A CLASHCORE_TCP -m owner --uid-owner "$uid" -p tcp -j REDIRECT --to-ports 17892 2>/dev/null || { tproxy_cleanup; return 1; }
  done
  # DNS：系统 netd 与普通应用统一交给 mihomo DNS，root/mihomo 自身不拦截
  iptables -t nat -A CLASHCORE_DNS -m owner ! --uid-owner 0 -p udp --dport 53 -j REDIRECT --to-ports 11053 2>/dev/null || { tproxy_cleanup; return 1; }
  iptables -t nat -A CLASHCORE_DNS -m owner ! --uid-owner 0 -p tcp --dport 53 -j REDIRECT --to-ports 11053 2>/dev/null || { tproxy_cleanup; return 1; }
  iptables -t nat -A OUTPUT -j CLASHCORE_TCP 2>/dev/null || { tproxy_cleanup; return 1; }
  iptables -t nat -A OUTPUT -j CLASHCORE_DNS 2>/dev/null || { tproxy_cleanup; return 1; }
  # UDP 非 DNS：REDIRECT 到 redir-port；mihomo 的 redir 监听器保留原始目标
  for uid in $uids; do
    iptables -t nat -A CLASHCORE_UDP -m owner --uid-owner "$uid" -p udp ! --dport 53 -j REDIRECT --to-ports 17892 2>/dev/null || { tproxy_cleanup; return 1; }
  done
  iptables -t nat -A OUTPUT -j CLASHCORE_UDP 2>/dev/null || { tproxy_cleanup; return 1; }
  # 防止勾选应用通过 IPv6 直连泄漏
  if command -v ip6tables >/dev/null 2>&1; then
    ip6tables -t filter -N CLASHCORE_V6 2>/dev/null || true
    for uid in $uids; do
      ip6tables -t filter -A CLASHCORE_V6 -m owner --uid-owner "$uid" -j REJECT 2>/dev/null || true
    done
    ip6tables -t filter -A OUTPUT -j CLASHCORE_V6 2>/dev/null || true
  fi
  return 0
}

profile_save(){ # 保存当前接口对应的应用/网站规则
  pif="${1:-$(cat "$STATE/profile" 2>/dev/null)}"
  [ -n "$pif" ] || pif=$(profile_key)
  [ -n "$pif" ] || return 0
  case "$pif" in *[!A-Za-z0-9_.-]*) return 0 ;; esac
  d="$PROFDIR/$pif"
  mkdir -p "$d" 2>/dev/null || return 0
  cp -f "$STATE/apps.txt" "$STATE/apps_direct.txt" "$STATE/app_policies.txt" "$STATE/sites.txt" "$STATE/direct_sites.txt" "$STATE/ipv6" "$STATE/mode" "$d/" 2>/dev/null
}

profile_load(){ # $1 新接口 $2 旧接口；读取新接口规则，没有就继承当前规则
  new="${1:-}"; old="${2:-$(cat "$STATE/profile" 2>/dev/null)}"
  [ -n "$new" ] || return 0
  case "$new" in *[!A-Za-z0-9_.-]*) return 0 ;; esac
  if [ -n "$old" ] && [ "$old" != "$new" ]; then profile_save "$old"; fi
  d="$PROFDIR/$new"
  if [ -d "$d" ]; then
    cp -f "$d/apps.txt" "$STATE/apps.txt" 2>/dev/null
    cp -f "$d/apps_direct.txt" "$STATE/apps_direct.txt" 2>/dev/null
    cp -f "$d/app_policies.txt" "$STATE/app_policies.txt" 2>/dev/null
    cp -f "$d/sites.txt" "$STATE/sites.txt" 2>/dev/null
    cp -f "$d/direct_sites.txt" "$STATE/direct_sites.txt" 2>/dev/null
    cp -f "$d/ipv6" "$STATE/ipv6" 2>/dev/null
    cp -f "$d/mode" "$STATE/mode" 2>/dev/null
  else
    mkdir -p "$d" 2>/dev/null
    cp -f "$STATE/apps.txt" "$STATE/apps_direct.txt" "$STATE/app_policies.txt" "$STATE/sites.txt" "$STATE/direct_sites.txt" "$STATE/ipv6" "$STATE/mode" "$d/" 2>/dev/null
  fi
}

extract_nodes(){ # 列出 proxies 里的节点名（过滤流量/到期类伪节点）
  f="${1:-}"
  [ -s "$f" ] || return 0
  blk=$(proxies_block "$f")
  first=$(printf '%s\n' "$blk" | grep -m1 -E '^[[:space:]]*-[[:space:]]' 2>/dev/null || true)
  [ -n "$first" ] || return 0
  pad=$(printf '%s' "$first" | sed 's/[^[:space:]].*//')
  cand=$(printf '%s\n' "$blk" | grep -E "^${pad}-[[:space:]]*(\{[[:space:]]*)?name:[[:space:]]*" 2>/dev/null || true)
  [ -n "$cand" ] || return 0
  printf '%s\n' "$cand" | while IFS= read -r line || [ -n "$line" ]; do
    [ -z "$line" ] && continue
    n=$(name_of_line "$line")
    [ -z "$n" ] && continue
    case "$n" in
      *剩余*|*流量*|*到期*|*过期*|*官网*|*套餐*|*重置*|*失联*|*时间*|*客服*) continue ;;
    esac
    printf '%s\n' "$n"
  done
}

emit_lan_direct(){
  printf '  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve\n'
  printf '  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve\n'
  printf '  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve\n'
  printf '  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve\n'
  printf '  - IP-CIDR,169.254.0.0/16,DIRECT,no-resolve\n'
  printf '  - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve\n'
  printf '  - IP-CIDR,224.0.0.0/4,DIRECT,no-resolve\n'
  printf '  - IP-CIDR6,fe80::/10,DIRECT,no-resolve\n'
  printf '  - IP-CIDR6,::1/128,DIRECT,no-resolve\n'
}

emit_site_rule(){ # $1 域名/通配符/CIDR  $2 DIRECT|PROXY
  _d=$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z' | sed 's/[[:space:]]//g')
  [ -n "$_d" ] || return 0
  _target="${2:-PROXY}"
  case "$_d" in
    \*.*) _d=${_d#\*.}; printf '  - DOMAIN-SUFFIX,%s,%s\n' "$_d" "$_target" ;;
    *:*/*) printf '  - IP-CIDR6,%s,%s,no-resolve\n' "$_d" "$_target" ;;
    */*) printf '  - IP-CIDR,%s,%s,no-resolve\n' "$_d" "$_target" ;;
    *[!a-z0-9.-]*) return 0 ;;
    *) printf '  - DOMAIN-SUFFIX,%s,%s\n' "$_d" "$_target" ;;
  esac
}

emit_site_file(){ # $1 文件 $2 DIRECT|PROXY
  _f="${1:-}"
  [ -s "$_f" ] || return 0
  while IFS= read -r _d || [ -n "$_d" ]; do
    [ -z "$_d" ] && continue
    case "$_d" in \#*) continue ;; esac
    emit_site_rule "$_d" "${2:-PROXY}"
  done < "$_f"
}

emit_package_file(){ # $1 文件 $2 DIRECT|PROXY
  _pf="${1:-}"
  [ -s "$_pf" ] || return 0
  while IFS= read -r _pkg || [ -n "$_pkg" ]; do
    _pkg=$(printf '%s' "$_pkg" | sed 's/[[:space:]]//g')
    [ -z "$_pkg" ] && continue
    case "$_pkg" in \#*) continue ;; esac
    case "$_pkg" in *[!A-Za-z0-9._-]*) continue ;; esac
    printf '  - PROCESS-NAME,%s,%s\n' "$_pkg" "${2:-PROXY}"
  done < "$_pf"
}

emit_app_policies(){
  _pf="$STATE/app_policies.txt"
  [ -s "$_pf" ] || return 0
  while IFS='|' read -r _pkg _pmode || [ -n "$_pkg" ]; do
    _pkg=$(printf '%s' "$_pkg" | sed 's/[[:space:]]//g')
    _pmode=$(printf '%s' "$_pmode" | sed 's/[[:space:]]//g')
    [ -n "$_pkg" ] || continue
    case "$_pkg" in *[!A-Za-z0-9._-]*) continue ;; esac
    case "$_pmode" in
      proxy) printf '  - PROCESS-NAME,%s,PROXY\n' "$_pkg" ;;
      direct) printf '  - PROCESS-NAME,%s,DIRECT\n' "$_pkg" ;;
      cn)
        printf '  - AND,((PROCESS-NAME,%s),(GEOIP,CN)),DIRECT\n' "$_pkg"
        printf '  - PROCESS-NAME,%s,PROXY\n' "$_pkg"
        ;;
    esac
  done < "$_pf"
}

pin_node(){ # $1 订阅文件 $2 节点名 -> 只含该节点的 provider yaml
  f="${1:-}"; target="${2:-}"
  [ -s "$f" ] && [ -n "$target" ] || return 0
  block=$(proxies_block "$f")
  [ -n "$block" ] || return 0
  first=$(printf '%s\n' "$block" | grep -m1 -E '^[[:space:]]*-[[:space:]]' 2>/dev/null || true)
  [ -n "$first" ] || return 0
  pad=$(printf '%s' "$first" | sed 's/[^[:space:]].*//')
  starts=$(printf '%s\n' "$block" | grep -n -E "^${pad}-[[:space:]]" 2>/dev/null | cut -d: -f1 || true)
  cand=$(printf '%s\n' "$block" | grep -n -E "^${pad}-[[:space:]]*(\{[[:space:]]*)?name:[[:space:]]*" 2>/dev/null || true)
  start=""
  if [ -n "$cand" ]; then
    while IFS= read -r ln; do
      [ -z "$ln" ] && continue
      num=${ln%%:*}
      rest=${ln#*:}
      nm=$(name_of_line "$rest")
      if [ "$nm" = "$target" ]; then start="$num"; break; fi
    done <<EOF
$cand
EOF
  fi
  [ -n "$start" ] || return 0
  total=$(printf '%s\n' "$block" | wc -l | tr -d ' ')
  end="$total"
  for st in $starts; do
    if [ "$st" -gt "$start" ] 2>/dev/null; then end=$((st - 1)); break; fi
  done
  printf 'proxies:\n'
  printf '%s\n' "$block" | sed -n "${start},${end}p"
}

gen_config(){
  init_dirs
  secret=$(cat "$STATE/secret" 2>/dev/null)
  ipv6=$(cat "$STATE/ipv6" 2>/dev/null)
  [ "$ipv6" = "1" ] || ipv6=0
  mode=$(cat "$STATE/mode" 2>/dev/null)
  [ "$mode" = "global" ] || mode=whitelist
  engine=$(cat "$STATE/engine" 2>/dev/null)
  [ "$engine" = "tproxy" ] || engine=tun
  has_cn=0
  grep -q '|cn' "$STATE/app_policies.txt" 2>/dev/null && has_cn=1
  dns_list=$(cat "$STATE/dns_servers" 2>/dev/null)
  [ -n "$dns_list" ] || dns_list="223.5.5.5,119.29.29.29"
  if printf '%s' "$dns_list" | grep -Eq '[^A-Za-z0-9.:/?=,&._-]'; then dns_list="223.5.5.5,119.29.29.29"; fi
  sub=$(cat "$STATE/current" 2>/dev/null)
  nodes=""
  subok=0
  if [ -n "$sub" ] && [ -s "$SUBS/$sub.yaml" ]; then
    nodes=$(extract_nodes "$SUBS/$sub.yaml")
    [ -n "$nodes" ] && subok=1
  fi
  node=$(cat "$STATE/node" 2>/dev/null)
  if [ -z "$node" ] || ! printf '%s\n' "$nodes" | grep -Fxq -- "$node"; then
    node="自动选择"
  fi
  pinok=0
  if [ "$subok" = 1 ] && [ "$node" != "自动选择" ]; then
    if pin_node "$SUBS/$sub.yaml" "$node" > "$DATA/pin.yaml.tmp" && [ -s "$DATA/pin.yaml.tmp" ]; then
      mv -f "$DATA/pin.yaml.tmp" "$DATA/pin.yaml"
      pinok=1
    else
      rm -f "$DATA/pin.yaml.tmp" "$DATA/pin.yaml"
      node="自动选择"
    fi
  fi
  if [ "$pinok" != 1 ]; then rm -f "$DATA/pin.yaml"; fi
  tmp="$CFG.tmp"
  {
    printf 'mixed-port: 0\n'
    printf 'port: 0\n'
    printf 'socks-port: 0\n'
    if [ "$engine" = "tproxy" ]; then
      printf 'redir-port: 17892\n'
    fi
    printf 'allow-lan: false\n'
    printf 'bind-address: 127.0.0.1\n'
    printf 'mode: rule\n'
    if [ "$has_cn" = 1 ]; then printf 'geodata-mode: true\n'; fi
    if [ "$ipv6" = "1" ]; then printf 'ipv6: true\n'; else printf 'ipv6: false\n'; fi
    printf 'log-level: warning\n'
    printf 'external-controller-unix: %s\n' "$RUN/api.sock"
    printf 'secret: %s\n' "$(yaml_q "$secret")"
    printf 'unified-delay: true\n'
    printf 'tcp-concurrent: true\n'
    printf 'find-process-mode: strict\n'
    iface=$(detect_interface)
    if [ -n "$iface" ]; then
      printf 'interface-name: %s\n' "$iface"
      printf '%s\n' "$iface" > "$STATE/iface"
    fi
    printf 'profile:\n'
    printf '  store-selected: false\n'
    if [ "$engine" = "tproxy" ]; then printf '  store-fake-ip: false\n'; else printf '  store-fake-ip: true\n'; fi
    printf 'dns:\n'
    printf '  enable: true\n'
    printf '  listen: 127.0.0.1:11053\n'
    if [ "$ipv6" = "1" ]; then printf '  ipv6: true\n'; else printf '  ipv6: false\n'; fi
    if [ "$engine" = "tproxy" ]; then
      printf '  enhanced-mode: redir-host\n'
    else
      printf '  enhanced-mode: fake-ip\n'
      printf '  fake-ip-range: 198.18.0.1/16\n'
      printf '  fake-ip-filter:\n'
      for f in '*.lan' '*.local' '+.local' 'localhost.ptlogin2.qq.com' '+.msftconnecttest.com' '+.msftncsi.com' 'time.*.com' 'ntp.*.com'; do
        printf '    - %s\n' "$(yaml_q "$f")"
      done
    fi
    printf '  default-nameserver: [223.5.5.5,119.29.29.29]\n'
    printf '  nameserver: [%s]\n' "$dns_list"
    printf '  proxy-server-nameserver: [223.5.5.5,119.29.29.29]\n'
    printf '  direct-nameserver: [%s]\n' "$dns_list"
    if [ "$engine" = "tproxy" ]; then
      printf 'tun:\n'
      printf '  enable: false\n'
    else
      printf 'tun:\n'
      printf '  enable: true\n'
      printf '  stack: mixed\n'
      printf '  device: utun\n'
      printf '  auto-route: true\n'
      if [ -n "$iface" ]; then
        printf '  auto-detect-interface: false\n'
      else
        printf '  auto-detect-interface: true\n'
      fi
      printf '  strict-route: false\n'
      printf '  mtu: 1400\n'
      printf '  dns-hijack:\n'
      printf '    - any:53\n'
      printf '    - tcp://any:53\n'
      if [ "$ipv6" = "1" ]; then
        printf '  inet6-address: [fdfe:dcba:9876::1/126]\n'
      fi
    fi
    printf 'sniffer:\n'
    printf '  enable: true\n'
    printf '  sniff:\n'
    printf '    HTTP:\n'
    printf '      ports: [80, 8080-8880]\n'
    printf '      override-destination: true\n'
    printf '    TLS:\n'
    printf '      ports: [443, 8443]\n'
    if [ "$engine" = "tproxy" ]; then printf '      override-destination: true\n'; fi
    printf '    QUIC:\n'
    printf '      ports: [443, 8443]\n'
    if [ "$subok" = 1 ]; then
      printf 'proxy-providers:\n'
      printf '  sub:\n'
      printf '    type: file\n'
      printf '    path: ./subs/%s.yaml\n' "$sub"
      printf '    health-check:\n'
      printf '      enable: true\n'
      printf "      url: 'https://www.gstatic.com/generate_204'\n"
      printf '      interval: 300\n'
      if [ "$pinok" = 1 ]; then
        printf '  pin:\n'
        printf '    type: file\n'
        printf '    path: ./pin.yaml\n'
        printf '    health-check:\n'
        printf '      enable: true\n'
        printf "      url: 'https://www.gstatic.com/generate_204'\n"
        printf '      interval: 300\n'
      fi
      printf 'proxy-groups:\n'
      printf '  - name: 自动选择\n'
      printf '    type: url-test\n'
      printf '    use: [sub]\n'
      printf "    url: 'https://www.gstatic.com/generate_204'\n"
      printf '    interval: 300\n'
      printf '    tolerance: 50\n'
      printf '  - name: PROXY\n'
      printf '    type: select\n'
      if [ "$pinok" = 1 ]; then
        printf '    use: [pin]\n'
      else
        printf '    proxies:\n'
        printf '      - 自动选择\n'
        printf '    use: [sub]\n'
      fi
      printf 'rules:\n'
      emit_lan_direct
      # 节点服务器自身必须直连，否则 Android TUN 可能把出站连接重新送回 utun
      emit_subscription_servers "$SUBS/$sub.yaml"
      emit_site_file "$STATE/direct_sites.txt" DIRECT
      emit_app_policies
      emit_package_file "$STATE/apps_direct.txt" DIRECT
      if [ "$mode" = "global" ]; then
        emit_site_file "$STATE/sites.txt" PROXY
        printf '  - MATCH,PROXY\n'
      else
        emit_package_file "$STATE/apps.txt" PROXY
        emit_site_file "$STATE/sites.txt" PROXY
        printf '  - MATCH,DIRECT\n'
      fi
    else
      printf 'rules:\n'
      printf '  - MATCH,DIRECT\n'
    fi
  } > "$tmp"
  mv -f "$tmp" "$CFG"
  if [ "$subok" = 1 ]; then echo 1 > "$STATE/ready"; else echo 0 > "$STATE/ready"; fi
  pkey=$(profile_key)
  if [ -n "$pkey" ]; then
    printf '%s\n' "$pkey" > "$STATE/profile"
    profile_save "$pkey"
  fi
}

ensure_dev_node(){
  [ -e /dev/net/tun ] && return 0
  if [ -e /dev/tun ]; then
    mkdir -p /dev/net 2>/dev/null
    ln -sf /dev/tun /dev/net/tun 2>/dev/null
  fi
  [ -e /dev/net/tun ]
}

mihomo_pid(){
  p=$(cat "$PIDFILE" 2>/dev/null)
  if [ -n "$p" ] && kill -0 "$p" 2>/dev/null && tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q 'mihomo'; then
    printf '%s\n' "$p"; return 0
  fi
  for p in $(pidof mihomo 2>/dev/null | tr -d '\r'); do
    if tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -q "$DATA"; then
      printf '%s\n' "$p"; return 0
    fi
  done
  return 1
}

is_running(){ [ -n "$(mihomo_pid)" ]; }

rotate_log(){
  [ -f "$LOG" ] || return 0
  sz=$(wc -c < "$LOG" 2>/dev/null || echo 0)
  if [ "$sz" -gt 2097152 ] 2>/dev/null; then
    mv -f "$LOG" "$LOG.1" 2>/dev/null
  fi
}

start_mihomo(){
  _nogen="${1:-}"
  init_dirs
  [ -x "$BIN" ] || chmod 755 "$BIN" 2>/dev/null
  [ -x "$BIN" ] || { set_error "mihomo binary missing"; log "mihomo binary missing"; return 1; }
  if is_running; then return 0; fi
  [ "$_nogen" = "nogen" ] || gen_config
  if [ "$(cat "$STATE/ready" 2>/dev/null)" != "1" ]; then
    set_error "no subscription"
    log "no subscription, skip start"
    return 2
  fi
  engine=$(cat "$STATE/engine" 2>/dev/null)
  [ "$engine" = "tproxy" ] || engine=tun
  if [ "$engine" = "tproxy" ]; then
    tproxy_cleanup
  else
    ensure_dev_node || { set_error "no /dev/net/tun"; log "no /dev/net/tun"; return 3; }
  fi
  if ! "$BIN" -t -d "$DATA" -f "$CFG" >> "$LOG" 2>&1; then
    set_error "config test failed"
    log "config test failed"
    return 4
  fi
  rotate_log
  if command -v setsid >/dev/null 2>&1; then
    setsid "$BIN" -d "$DATA" -f "$CFG" 9>&- >> "$LOG" 2>&1 &
  else
    "$BIN" -d "$DATA" -f "$CFG" 9>&- >> "$LOG" 2>&1 &
  fi
  pid=$!
  echo "$pid" > "$PIDFILE"
  sleep 1
  if is_running; then
    if [ "$engine" = "tproxy" ]; then
      if ! tproxy_setup; then
        set_error "tproxy rules failed"
        log "tproxy rules failed"
        stop_mihomo >/dev/null 2>&1
        return 6
      fi
    else
      tproxy_cleanup
    fi
    chmod 600 "$RUN/api.sock" 2>/dev/null || true
    set_error ""
    return 0
  fi
  set_error "mihomo failed to stay running"
  return 5
}

stop_mihomo(){
  p=$(mihomo_pid 2>/dev/null || true)
  if [ -n "$p" ]; then
    kill -TERM "$p" 2>/dev/null
    i=0
    while kill -0 "$p" 2>/dev/null && [ "$i" -lt 25 ]; do sleep 0.2; i=$((i+1)); done
    kill -0 "$p" 2>/dev/null && kill -KILL "$p" 2>/dev/null
  fi
  rm -f "$PIDFILE"
  if command -v ip >/dev/null 2>&1; then ip link del utun 2>/dev/null; fi
  tproxy_cleanup
  return 0
}

apply_unlocked(){
  init_dirs
  old="$DATA/config.yaml.prev"
  oldif=$(cat "$STATE/iface" 2>/dev/null || true)
  oldready=$(cat "$STATE/ready" 2>/dev/null || true)
  oldengine=$(cat "$STATE/engine" 2>/dev/null || true)
  [ -f "$CFG" ] && cp -f "$CFG" "$old" 2>/dev/null
  gen_config
  if [ ! -s "$CFG" ]; then
    set_error "config generation failed"
    log "config generation failed"
    return 4
  fi
  if [ "$(cat "$STATE/ready" 2>/dev/null)" = "1" ] && ! "$BIN" -t -d "$DATA" -f "$CFG" >> "$LOG" 2>&1; then
    set_error "new config test failed; rolled back"
    log "new config test failed; rolled back"
    if [ -s "$old" ]; then cp -f "$old" "$CFG" 2>/dev/null; fi
    [ -n "$oldif" ] && printf '%s\n' "$oldif" > "$STATE/iface"
    [ -n "$oldready" ] && printf '%s\n' "$oldready" > "$STATE/ready"
    [ -n "$oldengine" ] && printf '%s\n' "$oldengine" > "$STATE/engine"
    return 4
  fi
  enabled=$(cat "$STATE/enabled" 2>/dev/null || true)
  if [ "$enabled" = "1" ]; then
    stop_mihomo >/dev/null 2>&1
    if ! start_mihomo nogen; then
      set_error "mihomo start failed; restoring previous config"
      log "mihomo start failed; restoring previous config"
      stop_mihomo >/dev/null 2>&1
      if [ -s "$old" ]; then
        cp -f "$old" "$CFG" 2>/dev/null
        [ -n "$oldif" ] && printf '%s\n' "$oldif" > "$STATE/iface"
        [ -n "$oldready" ] && printf '%s\n' "$oldready" > "$STATE/ready"
        [ -n "$oldengine" ] && printf '%s\n' "$oldengine" > "$STATE/engine"
        start_mihomo nogen >/dev/null 2>&1 || set_error "rollback start failed"
      fi
      return 5
    fi
  else
    stop_mihomo
    set_error ""
  fi
}

apply(){
  mkdir -p "$RUN" 2>/dev/null
  _lock="$RUN/apply.lock.d"
  _wait=0
  while ! mkdir "$_lock" 2>/dev/null; do
    _pid=$(cat "$_lock/pid" 2>/dev/null)
    if [ -n "$_pid" ] && ! kill -0 "$_pid" 2>/dev/null; then
      rm -rf "$_lock"
      continue
    fi
    if [ -z "$_pid" ] && [ "$_wait" -ge 25 ]; then
      rm -rf "$_lock"
      continue
    fi
    _wait=$((_wait + 1))
    if [ "$_wait" -ge 75 ]; then
      log "apply busy"
      return 1
    fi
    sleep 0.2
  done
  printf '%s\n' "$$" > "$_lock/pid"
  apply_unlocked
  _rc=$?
  rm -rf "$_lock"
  return "$_rc"
}

list_subs(){
  cur=$(cat "$STATE/current" 2>/dev/null)
  for f in "$SUBS"/*.url; do
    [ -e "$f" ] || continue
    id=$(basename "$f" .url)
    name=$(cat "$SUBS/$id.name" 2>/dev/null)
    upd=$(cat "$SUBS/$id.updated" 2>/dev/null)
    act=0; [ "$id" = "$cur" ] && act=1
    printf '%s|%s|%s|%s\n' "$id" "$name" "$upd" "$act"
  done
}

valid_subscription_file(){
  _f="${1:-}"
  [ -s "$_f" ] || return 1
  grep -q '^proxies:' "$_f" 2>/dev/null || return 1
  grep -Eq '^[[:space:]]*-[[:space:]]*(\{[[:space:]]*)?name:' "$_f" 2>/dev/null
}

sub_add(){ # $1 名称(b64，可为空) $2 链接(b64)
  init_dirs
  if [ "${1:-}" = "-" ]; then name=""; else name=$(b64d "${1:-}"); fi
  url=$(b64d "${2:-}" | sed 's/[[:space:]]//g')
  case "$url" in http://*|https://*) ;; *) echo "ERR:订阅链接需以 http(s):// 开头"; return 1 ;; esac
  id="s$(date +%s 2>/dev/null || echo 0)"
  n=1
  while [ -e "$SUBS/$id.url" ]; do id="s$(date +%s)_$n"; n=$((n+1)); done
  [ -n "$name" ] || name="订阅 $(date '+%m-%d %H:%M' 2>/dev/null)"
  name=$(printf '%s' "$name" | tr -d '|\r\n' | sed 's/[[:space:]]*$//')
  printf '%s' "$name" > "$SUBS/$id.name"
  printf '%s' "$url" > "$SUBS/$id.url"
  if ! download "$url" "$SUBS/$id.yaml"; then
    rm -f "$SUBS/$id.name" "$SUBS/$id.url" "$SUBS/$id.yaml"
    echo "ERR:下载失败（网络或链接问题）"
    return 1
  fi
  if ! valid_subscription_file "$SUBS/$id.yaml"; then
    rm -f "$SUBS/$id.name" "$SUBS/$id.url" "$SUBS/$id.yaml"
    echo "ERR:不是 Clash 格式订阅（缺少 proxies:）"
    return 1
  fi
  date +%s > "$SUBS/$id.updated" 2>/dev/null
  if [ ! -s "$STATE/current" ]; then printf '%s' "$id" > "$STATE/current"; fi
  echo "OK:$id"
}

sub_update(){ # 可带 id
  init_dirs
  id="${1:-$(cat "$STATE/current" 2>/dev/null)}"
  [ -n "$id" ] || { echo "ERR:无订阅"; return 1; }
  url=$(cat "$SUBS/$id.url" 2>/dev/null)
  [ -n "$url" ] || { echo "ERR:订阅不存在"; return 1; }
  if download "$url" "$SUBS/$id.yaml.new"; then
    if ! valid_subscription_file "$SUBS/$id.yaml.new"; then
      rm -f "$SUBS/$id.yaml.new"
      echo "ERR:新订阅格式无效，保留旧订阅"
      return 1
    fi
    [ -f "$SUBS/$id.yaml" ] && cp -f "$SUBS/$id.yaml" "$SUBS/$id.yaml.bak"
    mv -f "$SUBS/$id.yaml.new" "$SUBS/$id.yaml"
    date +%s > "$SUBS/$id.updated" 2>/dev/null
    echo "OK"
  else
    rm -f "$SUBS/$id.yaml.new"
    echo "ERR:更新失败"
    return 1
  fi
}

sub_use(){
  id="${1:-}"
  [ -n "$id" ] && [ -e "$SUBS/$id.url" ] || { echo "ERR:订阅不存在"; return 1; }
  printf '%s' "$id" > "$STATE/current"
  echo "OK"
}

sub_del(){
  id="${1:-}"
  [ -n "$id" ] && [ -e "$SUBS/$id.url" ] || { echo "ERR:订阅不存在"; return 1; }
  rm -f "$SUBS/$id.yaml" "$SUBS/$id.yaml.new" "$SUBS/$id.name" "$SUBS/$id.url" "$SUBS/$id.updated"
  if [ "$(cat "$STATE/current" 2>/dev/null)" = "$id" ]; then
    nxt=$(list_subs | head -n 1 | cut -d'|' -f1)
    printf '%s' "$nxt" > "$STATE/current"
  fi
  echo "OK"
}

list_nodes(){
  sub=$(cat "$STATE/current" 2>/dev/null)
  [ -n "$sub" ] && [ -s "$SUBS/$sub.yaml" ] || return 0
  extract_nodes "$SUBS/$sub.yaml"
}

node_use(){ # b64 或 "-" 表示自动
  init_dirs
  if [ -z "${1:-}" ] || [ "$1" = "-" ]; then
    : > "$STATE/node"
  else
    b64d "$1" > "$STATE/node"
  fi
  echo "OK"
}

set_list(){ # $1 apps|sites  $2 b64
  init_dirs
  case "${1:-}" in
    apps) f="$STATE/apps.txt" ;;
    apps-direct) f="$STATE/apps_direct.txt" ;;
    app-policies) f="$STATE/app_policies.txt" ;;
    sites) f="$STATE/sites.txt" ;;
    direct-sites) f="$STATE/direct_sites.txt" ;;
    *) echo "ERR:bad list"; return 1 ;;
  esac
  b64d "${2:-}" > "$f"
  [ -s "$f" ] && printf '\n' >> "$f"
  echo "OK"
}

list_apps(){ # $1=all 时含系统应用
  if [ "${1:-}" = "all" ]; then
    out=$(pm list packages -U --user 0 2>/dev/null)
  else
    out=$(pm list packages -3 -U --user 0 2>/dev/null)
  fi
  printf '%s\n' "$out" | sed 's/^package://' | while IFS= read -r line; do
    [ -z "$line" ] && continue
    pkg=$(printf '%s' "$line" | sed 's/[[:space:]].*//')
    uid=$(printf '%s' "$line" | sed -n 's/.*uid:\([0-9][0-9]*\).*/\1/p')
    [ -n "$pkg" ] && printf '%s|%s\n' "$pkg" "$uid"
  done
}

api_get(){ # $1 b64 path
  path=$(b64d "${1:-}")
  [ -n "$path" ] || return 1
  secret=$(cat "$STATE/secret" 2>/dev/null)
  url="http://localhost$path"
  if command -v curl >/dev/null 2>&1; then
    curl -sS -m 8 --unix-socket "$RUN/api.sock" -H "Authorization: Bearer $secret" "$url" 2>/dev/null
  else
    echo "ERR:curl unavailable" >&2
    return 1
  fi
}

log_tail(){
  init_dirs
  n="${1:-40}"
  echo "--- ctl.log ---"
  tail -n "$n" "$CTLLOG" 2>/dev/null
  echo "--- mihomo.log ---"
  tail -n "$n" "$LOG" 2>/dev/null
}

status(){
  init_dirs
  p=$(mihomo_pid 2>/dev/null || true)
  sub=$(cat "$STATE/current" 2>/dev/null)
  nl=$(list_nodes)
  ncount=$(printf '%s\n' "$nl" | grep -c . || true)
  [ -n "$ncount" ] || ncount=0
  node=$(cat "$STATE/node" 2>/dev/null)
  if [ -z "$node" ] || ! printf '%s\n' "$nl" | grep -Fxq -- "$node"; then node="自动选择"; fi
  acount=$(grep -c . "$STATE/apps.txt" 2>/dev/null || true)
  adcount=$(grep -c . "$STATE/apps_direct.txt" 2>/dev/null || true)
  pcount=$(grep -c . "$STATE/app_policies.txt" 2>/dev/null || true)
  scount=$(grep -c . "$STATE/sites.txt" 2>/dev/null || true)
  dcount=$(grep -c . "$STATE/direct_sites.txt" 2>/dev/null || true)
  [ -n "$acount" ] || acount=0
  [ -n "$adcount" ] || adcount=0
  [ -n "$pcount" ] || pcount=0
  [ -n "$scount" ] || scount=0
  subcount=$(ls "$SUBS"/*.url 2>/dev/null | wc -l | tr -d ' ')
  ver=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null)
  echo "enabled=$(cat "$STATE/enabled" 2>/dev/null || echo 0)"
  if [ -n "$p" ]; then echo "running=1"; else echo "running=0"; fi
  echo "pid=${p:-}"
  echo "ready=$(cat "$STATE/ready" 2>/dev/null || echo 0)"
  echo "sub=${sub:-}"
  echo "subname=$(cat "$SUBS/$sub.name" 2>/dev/null)"
  echo "updated=$(cat "$SUBS/$sub.updated" 2>/dev/null)"
  echo "node=${node}"
  echo "nodes=${ncount:-0}"
  echo "apps=${acount:-0}"
  echo "apps_direct=${adcount:-0}"
  echo "app_policies=${pcount:-0}"
  echo "sites=${scount:-0}"
  echo "direct_sites=${dcount:-0}"
  echo "subs=${subcount:-0}"
  echo "version=${ver:-}"
  echo "iface=$(cat "$STATE/iface" 2>/dev/null)"
  echo "ipv6=$(cat "$STATE/ipv6" 2>/dev/null || echo 0)"
  echo "autoupdate=$(cat "$STATE/auto_update_hours" 2>/dev/null || echo 24)"
  echo "dns_servers=$(cat "$STATE/dns_servers" 2>/dev/null)"
  echo "mode=$(cat "$STATE/mode" 2>/dev/null || echo whitelist)"
  echo "engine=$(cat "$STATE/engine" 2>/dev/null || echo tun)"
  if [ -e /sys/class/net/utun ]; then echo "tun=1"; else echo "tun=0"; fi
  echo "error=$(cat "$LASTERR" 2>/dev/null)"
}

auto_update(){
  sub=$(cat "$STATE/current" 2>/dev/null)
  [ -n "$sub" ] || return 0
  hours=$(cat "$STATE/auto_update_hours" 2>/dev/null)
  case "$hours" in ''|*[!0-9]*) hours=24 ;; esac
  [ "$hours" -ge 1 ] 2>/dev/null || hours=24
  last=$(cat "$SUBS/$sub.updated" 2>/dev/null || echo 0)
  now=$(date +%s 2>/dev/null || echo 0)
  [ "$now" -gt 0 ] 2>/dev/null || return 0
  [ $((now - last)) -gt $((hours * 3600)) ] 2>/dev/null || return 0
  la=$(cat "$STATE/last_try" 2>/dev/null || echo 0)
  [ $((now - la)) -gt 3600 ] 2>/dev/null || return 0
  date +%s > "$STATE/last_try" 2>/dev/null
  if sub_update "$sub" >/dev/null 2>&1; then
    log "auto updated $sub"
    apply >/dev/null 2>&1
  fi
}

set_ipv6(){
  init_dirs
  case "${1:-0}" in 1) printf '1\n' > "$STATE/ipv6" ;; *) printf '0\n' > "$STATE/ipv6" ;; esac
  apply
  echo "OK"
}

set_autoupdate(){
  init_dirs
  h="${1:-24}"
  case "$h" in ''|*[!0-9]*) echo "ERR:bad hours"; return 1 ;; esac
  [ "$h" -ge 1 ] 2>/dev/null || h=24
  printf '%s\n' "$h" > "$STATE/auto_update_hours"
  echo "OK"
}

set_dns(){
  init_dirs
  v=$(b64d "${1:-}" | tr -d '[:space:]')
  if [ -z "$v" ]; then
    printf '' > "$STATE/dns_servers"
    apply >/dev/null 2>&1
    echo "OK"
    return 0
  fi
  if printf '%s' "$v" | grep -Eq '[^A-Za-z0-9.:/?=,&._-]'; then echo "ERR:bad DNS"; return 1; fi
  printf '%s' "$v" > "$STATE/dns_servers"
  apply >/dev/null 2>&1
  echo "OK"
}

set_mode(){
  init_dirs
  case "${1:-}" in
    global) printf 'global\n' > "$STATE/mode" ;;
    *) printf 'whitelist\n' > "$STATE/mode" ;;
  esac
  apply >/dev/null 2>&1
  echo "OK"
}

set_engine(){
  init_dirs
  oldeng=$(cat "$STATE/engine" 2>/dev/null || echo tun)
  case "${1:-}" in
    tproxy)
      if [ "$(cat "$STATE/mode" 2>/dev/null)" = "global" ]; then
        echo "ERR:global mode requires whitelist for tproxy"
        return 1
      fi
      printf 'tproxy\n' > "$STATE/engine"
      ;;
    *) printf 'tun\n' > "$STATE/engine" ;;
  esac
  if ! apply >/dev/null 2>&1; then
    printf '%s\n' "$oldeng" > "$STATE/engine"
    apply >/dev/null 2>&1 || true
    echo "ERR:engine apply failed; restored"
    return 1
  fi
  echo "OK"
}

validate_cfg(){
  init_dirs
  [ -s "$CFG" ] || { echo "ERR:no config"; return 1; }
  if "$BIN" -t -d "$DATA" -f "$CFG" >> "$LOG" 2>&1; then echo "OK"; else echo "ERR:config invalid"; return 1; fi
}

recover(){
  init_dirs
  printf '0\n' > "$STATE/enabled"
  stop_mihomo >/dev/null 2>&1
  gen_config
  set_error ""
  log "recover: proxy disabled and TUN stopped"
  echo "OK"
}

health(){
  init_dirs
  p=$(mihomo_pid 2>/dev/null || true)
  echo "running=$([ -n "$p" ] && echo 1 || echo 0)"
  echo "pid=${p:-}"
  if [ -e /sys/class/net/utun ]; then echo "tun=1"; else echo "tun=0"; fi
  echo "iface=$(detect_interface)"
  echo "iface_state=$(cat "$STATE/iface" 2>/dev/null)"
  echo "api=$([ -n "$p" ] && api_get "$(printf '/version' | base64 | tr -d '\n')" 2>/dev/null | grep -q '"version"' && echo 1 || echo 0)"
  echo "error=$(cat "$LASTERR" 2>/dev/null)"
}

backup_config(){
  init_dirs
  ts=$(date '+%Y%m%d-%H%M%S' 2>/dev/null || echo now)
  d="$DATA/backups/$ts"
  mkdir -p "$d/state" "$d/subs" 2>/dev/null
  cp -f "$STATE"/*.txt "$STATE"/ipv6 "$STATE"/auto_update_hours "$STATE"/node "$STATE"/current "$STATE"/secret "$STATE"/mode "$STATE"/engine "$STATE"/profile "$STATE"/dns_servers "$d/state/" 2>/dev/null
  cp -f "$CFG" "$d/config.yaml" 2>/dev/null
  cp -f "$DATA/pin.yaml" "$d/pin.yaml" 2>/dev/null
  cp -f "$SUBS"/*.yaml "$SUBS"/*.url "$SUBS"/*.name "$SUBS"/*.updated "$d/subs/" 2>/dev/null
  echo "$d"
}

list_backups(){
  init_dirs
  for d in "$DATA/backups"/*; do
    [ -d "$d" ] || continue
    basename "$d" 2>/dev/null
  done
}

dns_status(){
  mode=$(settings get global private_dns_mode 2>/dev/null || echo unknown)
  spec=$(settings get global private_dns_specifier 2>/dev/null || true)
  echo "private_dns_mode=$mode"
  echo "private_dns_specifier=$spec"
  echo "dns_props=$(getprop 2>/dev/null | grep -E '^\[net\.dns[0-9]*\]' | tr '\n' ' ' | sed 's/[[:space:]]*$//')"
}

diagnose(){
  init_dirs
  echo "version=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null)"
  echo "enabled=$(cat "$STATE/enabled" 2>/dev/null || echo 0)"
  echo "running=$([ -n "$(mihomo_pid 2>/dev/null || true)" ] && echo 1 || echo 0)"
  echo "engine=$(cat "$STATE/engine" 2>/dev/null || echo tun)"
  echo "mode=$(cat "$STATE/mode" 2>/dev/null || echo whitelist)"
  echo "iface=$(cat "$STATE/iface" 2>/dev/null)"
  echo "profile=$(cat "$STATE/profile" 2>/dev/null)"
  echo "tun=$([ -e /sys/class/net/utun ] && echo 1 || echo 0)"
  echo "nat_chains=$(iptables -t nat -S 2>/dev/null | grep -c CLASHCORE || true)"
  echo "udp_rules=$(iptables -t nat -S CLASHCORE_UDP 2>/dev/null | grep -c REDIRECT || true)"
  echo "ports=$(ss -ltnup 2>/dev/null | grep -E '17892|11053|7890|9090' | cut -c1-180 | tr '\n' ';')"
  echo "geoip=$([ -s "$DATA/GeoIP.dat" ] && echo 1 || echo 0)"
  echo "private_dns=$(settings get global private_dns_mode 2>/dev/null || echo unknown)"
  echo "error=$(cat "$LASTERR" 2>/dev/null)"
}

config_export(){
  init_dirs
  for _f in apps.txt apps_direct.txt app_policies.txt sites.txt direct_sites.txt mode engine ipv6 auto_update_hours dns_servers node; do
    [ -f "$STATE/$_f" ] || : > "$STATE/$_f"
    _b=$(base64 "$STATE/$_f" 2>/dev/null | tr -d '\r\n')
    printf '%s|%s\n' "$_f" "$_b"
  done
}

config_import(){
  init_dirs
  _in=$(b64d "${1:-}")
  printf '%s\n' "$_in" | while IFS='|' read -r _f _v || [ -n "$_f" ]; do
    case "$_f" in
      apps.txt|apps_direct.txt|app_policies.txt|sites.txt|direct_sites.txt|mode|engine|ipv6|auto_update_hours|dns_servers|node)
        printf '%s' "$_v" | base64 -d > "$STATE/$_f" 2>/dev/null
        ;;
    esac
  done
  apply >/dev/null 2>&1
  echo "OK"
}

log_export(){
  init_dirs
  { tail -n 120 "$CTLLOG" 2>/dev/null; tail -n 120 "$LOG" 2>/dev/null; } | sed -E 's#https?://[^[:space:]]+#https://[REDACTED]#g; s/(token|secret|password)=[^[:space:]]+/\1=[REDACTED]/g'
}

core_info(){
  if [ -x "$BIN" ]; then
    "$BIN" -v 2>/dev/null | head -n 1
  else
    echo "missing"
  fi
}

core_update(){ # $1 b64 下载地址；下载后校验，失败自动恢复旧内核
  url=$(b64d "${1:-}")
  case "$url" in http://*|https://*) ;; *) echo "ERR:bad url"; return 1 ;; esac
  init_dirs
  tmp="$DATA/mihomo.new"
  raw="$DATA/mihomo.download"
  rm -f "$tmp" "$raw"
  if ! download "$url" "$raw"; then
    rm -f "$raw"
    echo "ERR:download failed"
    return 1
  fi
  : > "$tmp"
  if command -v gzip >/dev/null 2>&1; then
    gzip -dc "$raw" > "$tmp" 2>/dev/null || true
  elif [ -n "$BB" ]; then
    "$BB" gzip -dc "$raw" > "$tmp" 2>/dev/null || true
  fi
  if [ ! -s "$tmp" ]; then cp -f "$raw" "$tmp"; fi
  rm -f "$raw"
  chmod 755 "$tmp" 2>/dev/null
  if [ ! -s "$tmp" ] || ! "$tmp" -v >/dev/null 2>&1; then
    rm -f "$tmp"
    echo "ERR:invalid mihomo binary"
    return 1
  fi
  cp -f "$BIN" "$BIN.bak" 2>/dev/null
  was=$(cat "$STATE/enabled" 2>/dev/null || echo 0)
  stop_mihomo >/dev/null 2>&1
  mv -f "$tmp" "$BIN" 2>/dev/null || { cp -f "$BIN.bak" "$BIN" 2>/dev/null; echo "ERR:replace failed"; return 1; }
  chmod 755 "$BIN"
  if [ "$was" = "1" ] && ! start_mihomo nogen >/dev/null 2>&1; then
    cp -f "$BIN.bak" "$BIN" 2>/dev/null
    chmod 755 "$BIN"
    start_mihomo nogen >/dev/null 2>&1 || true
    echo "ERR:new core failed; rolled back"
    return 1
  fi
  echo "OK"
}

restore_config(){
  init_dirs
  name="${1:-}"
  case "$name" in ''|*/*|*..*) echo "ERR:bad backup"; return 1 ;; esac
  d="$DATA/backups/$name"
  [ -d "$d" ] || { echo "ERR:backup not found"; return 1; }
  cp -f "$d/state"/* "$STATE/" 2>/dev/null
  [ -s "$d/config.yaml" ] && cp -f "$d/config.yaml" "$CFG"
  cp -f "$d/subs"/* "$SUBS/" 2>/dev/null
  [ -s "$d/pin.yaml" ] && cp -f "$d/pin.yaml" "$DATA/pin.yaml"
  apply >/dev/null 2>&1
  echo "OK"
}

daemon(){
  init_dirs
  lock="$RUN/daemon.lock"
  if ! mkdir "$lock" 2>/dev/null; then
    old=$(cat "$lock/pid" 2>/dev/null)
    if [ -n "$old" ] && kill -0 "$old" 2>/dev/null; then exit 0; fi
    rm -rf "$lock"
    mkdir "$lock" 2>/dev/null || exit 0
  fi
  echo $$ > "$lock/pid"
  trap 'rm -rf "$lock"' EXIT
  trap 'exit 0' INT TERM
  while true; do
    if [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ]; then
      if is_running; then stop_mihomo; fi
      sleep 8
      continue
    fi
    enabled=$(cat "$STATE/enabled" 2>/dev/null || echo 0)
    if [ "$enabled" = "1" ] && [ "$(cat "$STATE/ready" 2>/dev/null)" = "1" ]; then
      if ! is_running; then
        sleep 1
        if ! is_running; then
          apply >> "$CTLLOG" 2>&1
          rc=$?
          if [ "$rc" -ne 0 ]; then sleep 22; fi
        fi
      else
        cur=$(detect_interface)
        curkey=$(profile_key)
        oldif=$(cat "$STATE/iface" 2>/dev/null)
        oldkey=$(cat "$STATE/profile" 2>/dev/null)
        _need=0
        if [ -n "$cur" ] && [ "$cur" != "$oldif" ]; then _need=1; fi
        if [ -n "$curkey" ] && [ "$curkey" != "$oldkey" ]; then _need=1; fi
        if [ "$_need" = "1" ]; then
          log "network changed: ${oldif:-empty}/${oldkey:-empty} -> ${cur:-empty}/${curkey:-empty}"
          profile_load "$curkey" "$oldkey"
          apply >/dev/null 2>&1
        else
          auto_update
        fi
      fi
    else
      if is_running; then stop_mihomo; fi
    fi
    sleep 8
  done
}

cmd="${1:-}"
shift 2>/dev/null || true
case "$cmd" in
  init) init_dirs ;;
  status) status ;;
  gen) gen_config ;;
  apply) apply ;;
  enable) printf '%s' "${1:-0}" > "$STATE/enabled"; apply ;;
  start) start_mihomo; echo "rc=$?" ;;
  stop) stop_mihomo ;;
  restart) stop_mihomo; start_mihomo; echo "rc=$?" ;;
  subs) list_subs ;;
  sub-add) sub_add "${1:-}" "${2:-}" ;;
  sub-update) sub_update "${1:-}" ;;
  sub-use) sub_use "${1:-}" ;;
  sub-del) sub_del "${1:-}" ;;
  nodes) list_nodes ;;
  node-use) node_use "${1:-}" ;;
  setlist) set_list "${1:-}" "${2:-}" ;;
  apps) list_apps ;;
  apps-all) list_apps all ;;
  api-get) api_get "${1:-}" ;;
  log) log_tail "${1:-60}" ;;
  gen-nodes) list_nodes ;;
  set-ipv6) set_ipv6 "${1:-0}" ;;
  set-autoupdate) set_autoupdate "${1:-24}" ;;
  set-dns) set_dns "${1:-}" ;;
  set-mode) set_mode "${1:-whitelist}" ;;
  set-engine) set_engine "${1:-tun}" ;;
  validate) validate_cfg ;;
  recover) recover ;;
  health) health ;;
  backup) backup_config ;;
  backups) list_backups ;;
  restore) restore_config "${1:-}" ;;
  connections) api_get "$(printf '/connections' | base64 | tr -d '\n')" ;;
  dns) dns_status ;;
  core-info) core_info ;;
  diagnose) diagnose ;;
  export) config_export ;;
  import) config_import "${1:-}" ;;
  log-export) log_export ;;
  core-update) core_update "${1:-}" ;;
  tproxy-setup) tproxy_setup; echo "rc=$?" ;;
  tproxy-clean) tproxy_cleanup; echo "OK" ;;
  daemon) daemon ;;
  *) echo "usage: ctl.sh <status|apply|enable 0/1|subs|sub-add|sub-update|sub-use|sub-del|nodes|node-use|setlist|apps|apps-all|api-get|log|health|validate|recover|backup|restore|daemon>" ;;
esac
