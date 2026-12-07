#!/system/bin/sh
# ===== 隐私护盾 - WebUI 后端 API v3 =====
# 用法：api.sh status | series | events | set <k> <v> | add <pkg> | remove <pkg> | reload | rules | logs

MODDIR=${0%/*}
MODDIR=${MODDIR%/common}
CFG="$MODDIR/common/config.sh"
[ -f "$CFG" ] && . "$CFG"

STATS_DIR="$MODDIR/stats"
SAMPLES="$STATS_DIR/samples.csv"
TOTALS="$STATS_DIR/totals"
SINCE="$STATS_DIR/since"

LAN4="10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 224.0.0.0/4"
LAN6="fe80::/10 ff00::/8"
GUARD_UID_MIN=10000

jesc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

get_uid() {
  _pkg=$1
  _uid=""
  _line=$(dumpsys package "$_pkg" 2>/dev/null | grep -m1 "userId=")
  [ -n "$_line" ] && _uid=$(echo "$_line" | sed 's/.*userId=\([0-9]*\).*/\1/')
  if [ -z "$_uid" ]; then
    _p=$(pm list packages -U "$_pkg" 2>/dev/null | head -1)
    [ -n "$_p" ] && _uid=$(echo "$_p" | sed 's/.*uid://')
  fi
  echo "$_uid"
}

is_installed() { pm path "$1" >/dev/null 2>&1 && echo 1 || echo 0; }
have4() { iptables  -C OUTPUT -m owner --uid-owner "$1" -j REJECT >/dev/null 2>&1 && echo 1 || echo 0; }
have6() { ip6tables -C OUTPUT -m owner --uid-owner "$1" -j REJECT >/dev/null 2>&1 && echo 1 || echo 0; }
cur4() { iptables  -L OUTPUT -n -v 2>/dev/null | awk -v u="UID match $1 " 'index($0,u)>0 && index($0,"REJECT")>0 {print $1" "$2; exit}'; }
cur6() { ip6tables -L OUTPUT -n -v 2>/dev/null | awk -v u="UID match $1 " 'index($0,u)>0 && index($0,"REJECT")>0 {print $1" "$2; exit}'; }

svc_pid() { ps -A -o PID,ARGS 2>/dev/null | grep 'privacy_shield/servic[e].sh' | awk '{print $1}' | head -1; }

fw_detect() {
  if command -v iptables >/dev/null 2>&1 && iptables -L OUTPUT -n >/dev/null 2>&1; then echo iptables
  elif command -v nft >/dev/null 2>&1; then echo nft
  else echo none; fi
}

clean_uid() {
  _u=$1
  i=0; while [ $i -lt 20 ]; do iptables -D OUTPUT -m owner --uid-owner "$_u" -j REJECT 2>/dev/null || break; i=$((i+1)); done
  for n in $LAN4; do iptables -D OUTPUT -m owner --uid-owner "$_u" -d "$n" -j ACCEPT 2>/dev/null; done
  i=0; while [ $i -lt 20 ]; do ip6tables -D OUTPUT -m owner --uid-owner "$_u" -j REJECT 2>/dev/null || break; i=$((i+1)); done
  for n in $LAN6; do ip6tables -D OUTPUT -m owner --uid-owner "$_u" -d "$n" -j ACCEPT 2>/dev/null; done
}

do_reload() {
  _old=$(svc_pid)
  [ -n "$_old" ] && kill "$_old" 2>/dev/null; [ -n "$_old" ] && sleep 1 && kill -9 "$_old" 2>/dev/null
  sleep 1
  setsid sh "$MODDIR/service.sh" >/dev/null 2>&1 &
}

# 时间窗汇总：$1 = 秒数，输出 "包数 字节"
win_sum() {
  if [ -s "$SAMPLES" ]; then
    awk -F, -v n="$NOW" -v w="$1" '{t=$1+0; if(t>=n-w){p+=$3+0; b+=$4+0}} END{print p+0, b+0}' "$SAMPLES"
  else
    echo "0 0"
  fi
}

# ---------- status ----------
cmd_status() {
  NOW=$(date +%s 2>/dev/null); case "$NOW" in ''|*[!0-9]*) NOW=0 ;; esac

  cnt=0; [ -f "$MODDIR/count" ] && cnt=$(cat "$MODDIR/count" 2>/dev/null)
  case "$cnt" in ''|*[!0-9]*) cnt=0 ;; esac
  since=0; [ -f "$SINCE" ] && since=$(cat "$SINCE" 2>/dev/null)
  case "$since" in ''|*[!0-9]*) since=0 ;; esac

  totp=0; totb=0
  if [ -f "$TOTALS" ]; then
    set -- $(awk '{p+=$2; b+=$3} END{print p+0, b+0}' "$TOTALS" 2>/dev/null)
    totp=${1:-0}; totb=${2:-0}
  fi

  set -- $(win_sum 600);  w10p=$1; w10b=$2
  set -- $(win_sum 3600); w60p=$1; w60b=$2

  pid=$(svc_pid)
  [ -n "$pid" ] && pidjson="\"$pid\"" || pidjson="null"
  fw=$(fw_detect)

  t=""; sep=""
  for pkg in $TARGET_PACKAGES; do
    u=$(get_uid "$pkg"); inst=$(is_installed "$pkg")
    guard=0; r4=0; r6=0; cp=0; cb=0; ap=0; ab=0
    case "$u" in ''|*[!0-9]*) ;; *)
      if [ "$u" -lt "$GUARD_UID_MIN" ]; then guard=1; fi
      r4=$(have4 "$u"); r6=$(have6 "$u")
      a=$(cur4 "$u"); set -- $a; p4=${1:-0}; y4=${2:-0}
      b=$(cur6 "$u"); set -- $b; p6=${1:-0}; y6=${2:-0}
      cp=$((p4 + p6)); cb=$((y4 + y6))
      line=$(grep -m1 "^$u " "$TOTALS" 2>/dev/null)
      if [ -n "$line" ]; then
        ap=$(echo "$line" | awk '{print $2+0}')
        ab=$(echo "$line" | awk '{print $3+0}')
      fi
      ;;
    esac
    t="$t$sep{\"pkg\":\"$(jesc "$pkg")\",\"uid\":\"$u\",\"installed\":$inst,\"guard\":$guard,\"rule4\":$r4,\"rule6\":$r6,\"cur_pkts\":$cp,\"cur_bytes\":$cb,\"acc_pkts\":$ap,\"acc_bytes\":$ab}"
    sep=","
  done

  printf '{"ok":true,"fw":"%s","pid":%s,"builds":%s,"since":%s,"now":%s,"interval":%s,"lan_allow":%s,"restrict_appops":%s,"restrict_location":%s,"hard_disable":%s,"totals":{"pkts":%s,"bytes":%s},"win10":{"pkts":%s,"bytes":%s},"win60":{"pkts":%s,"bytes":%s},"targets":[%s]}\n' \
    "$fw" "$pidjson" "$cnt" "$since" "$NOW" "${GUARD_INTERVAL:-60}" "${LAN_ALLOW:-1}" "${RESTRICT_APPOPS:-1}" "${RESTRICT_LOCATION:-1}" "${HARD_DISABLE:-0}" \
    "$totp" "$totb" "$w10p" "$w10b" "$w60p" "$w60b" "$t"
}

# ---------- series（最近 24 小时按小时聚合）----------
cmd_series() {
  now=$(date +%s 2>/dev/null); [ -z "$now" ] && now=0
  start=$((now - 86400)); start=$((start - start % 3600))
  if [ -s "$SAMPLES" ]; then
    awk -F, -v s="$start" '
      BEGIN{for(i=0;i<24;i++){p[i]=0;b[i]=0}}
      {t=$1+0; if(t>=s){h=int((t-s)/3600); if(h>=0&&h<24){p[h]+=$3+0; b[h]+=$4+0}}}
      END{for(i=0;i<24;i++) printf "%d %d %d\n", s+i*3600, p[i], b[i]}
    ' "$SAMPLES"
  else
    i=0; while [ $i -lt 24 ]; do echo "$((start + i*3600)) 0 0"; i=$((i+1)); done
  fi | awk '{printf "%s{\"t\":%s,\"pkts\":%s,\"bytes\":%s}", (NR>1?",":""), $1, $2, $3}' | \
    { read -r body; printf '{"ok":true,"hours":[%s]}\n' "$body"; }
}

# ---------- events（最近 20 条采样事件，含时间戳）----------
cmd_events() {
  map=""
  for pkg in $TARGET_PACKAGES; do
    u=$(get_uid "$pkg")
    case "$u" in ''|*[!0-9]*) continue ;; esac
    map="$map$u:$pkg;"
  done
  if [ -s "$SAMPLES" ]; then
    tail -300 "$SAMPLES" | awk -F, -v m="$map" '
      BEGIN{n=split(m, arr, ";"); for(i=1;i<=n;i++){split(arr[i], kv, ":"); name[kv[1]]=kv[2]}}
      {c[NR]=$0}
      END{for(i=NR;i>=1 && cnt<20;i--){split(c[i], f, ","); u=f[2]; nm=name[u]; if(nm=="") nm="uid:" u; printf "%s{\"t\":%s,\"uid\":%s,\"pkg\":\"%s\",\"pkts\":%s,\"bytes\":%s}\n", (cnt++?",":""), f[1], u, nm, f[3], f[4]}}' | \
      { read -r body; printf '{"ok":true,"events":[%s]}\n' "$body"; }
  else
    echo '{"ok":true,"events":[]}'
  fi
}

# ---------- 配置写操作 ----------
cmd_set() {
  key=$1; val=$2
  case "$key" in
    LAN_ALLOW|RESTRICT_APPOPS|RESTRICT_LOCATION|HARD_DISABLE|GUARD_INTERVAL) ;;
    *) echo '{"ok":false,"msg":"非法配置项"}'; return 1 ;;
  esac
  case "$val" in ''|*[!0-9]*) echo '{"ok":false,"msg":"值必须是数字"}'; return 1 ;; esac
  sed -i "s/^$key=[^ ]*/$key=$val/" "$CFG" || { echo '{"ok":false,"msg":"写入失败"}'; return 1; }
  do_reload
  echo "{\"ok\":true,\"msg\":\"$key=$val 已保存并重载\"}"
}

cmd_add() {
  pkg=$1
  [ -z "$pkg" ] && { echo '{"ok":false,"msg":"包名不能为空"}'; return 1; }
  echo "$pkg" | grep -qE '^[a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+$' || { echo '{"ok":false,"msg":"包名格式不正确"}'; return 1; }
  [ "$(is_installed "$pkg")" = "0" ] && { echo '{"ok":false,"msg":"该包未安装"}'; return 1; }
  for p in $TARGET_PACKAGES; do
    [ "$p" = "$pkg" ] && { echo '{"ok":false,"msg":"已在拦截列表中"}'; return 1; }
  done
  u=$(get_uid "$pkg")
  case "$u" in ''|*[!0-9]*) echo '{"ok":false,"msg":"无法解析 UID"}'; return 1 ;; esac
  if [ "$u" -lt "$GUARD_UID_MIN" ]; then
    echo "{\"ok\":false,\"msg\":\"拒绝：UID $u < $GUARD_UID_MIN（系统共享 UID，会切断 system_server/NTP 等整组进程）\"}"
    return 1
  fi
  awk -v p="$pkg" '/^"$/{print p}1' "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
  chmod 644 "$CFG"
  do_reload
  echo "{\"ok\":true,\"msg\":\"已添加 $pkg (uid=$u) 并重载\"}"
}

cmd_remove() {
  pkg=$1
  [ -z "$pkg" ] && { echo '{"ok":false,"msg":"包名不能为空"}'; return 1; }
  awk -v p="$pkg" '$0!=p' "$CFG" > "$CFG.tmp" && mv "$CFG.tmp" "$CFG"
  chmod 644 "$CFG"
  u=$(get_uid "$pkg")
  [ -n "$u" ] && clean_uid "$u"
  do_reload
  echo "{\"ok\":true,\"msg\":\"已移除 $pkg 并清除其拦截规则\"}"
}

cmd_rules() {
  echo "===== iptables OUTPUT ====="
  iptables -L OUTPUT -n -v --line-numbers 2>&1 | grep -E 'REJECT|UID match|Chain OUTPUT'
  echo
  echo "===== ip6tables OUTPUT ====="
  ip6tables -L OUTPUT -n -v --line-numbers 2>&1 | grep -E 'REJECT|UID match|Chain OUTPUT'
}

cmd_logs() { /system/bin/logcat -d -s PrivacyShield 2>/dev/null | tail -30; }

case "$1" in
  status) cmd_status ;;
  series) cmd_series ;;
  events) cmd_events ;;
  set)    cmd_set "$2" "$3" ;;
  add)    cmd_add "$2" ;;
  remove) cmd_remove "$2" ;;
  reload) do_reload; echo '{"ok":true,"msg":"服务已重载"}' ;;
  rules)  cmd_rules ;;
  logs)   cmd_logs ;;
  *) echo '{"ok":false,"msg":"用法: api.sh status|series|events|set|add|remove|reload|rules|logs"}' ;;
esac
