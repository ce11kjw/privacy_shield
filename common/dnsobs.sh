#!/system/bin/sh
# ===== 实时域名观察：tcpdump 抓 DNS 查询，落库供面板展示与一键封禁 =====
# 只观察 A/AAAA/HTTPS 查询，不抓正文；DNS 请求量很小，开销可忽略

DNS_CSV="$DG_DIR/dns.csv"
DNS_PID="$DG_DIR/dns.pid"
DNS_MAX_LINES=30000

dnsobs_available() {
  [ -x /system/bin/tcpdump ] && return 0
  command -v tcpdump >/dev/null 2>&1 && return 0
  return 1
}

dnsobs_running() {
  p=$(cat "$DNS_PID" 2>/dev/null)
  [ -n "$p" ] && kill -0 "$p" 2>/dev/null && return 0
  ps -A -o ARGS 2>/dev/null | grep -q "[t]cpdump -i any -nn -l" && return 0
  return 1
}

dnsobs_stop() {
  p=$(cat "$DNS_PID" 2>/dev/null)
  [ -n "$p" ] && kill "$p" 2>/dev/null
  sleep 1
  for q in $(ps -A -o PID,ARGS 2>/dev/null | grep "[t]cpdump -i any -nn -l" | awk '{print $1}'); do
    kill -9 "$q" 2>/dev/null
  done
  rm -f "$DNS_PID" 2>/dev/null
  /system/bin/log -t PrivacyShield "[域名] 观察已停止" 2>/dev/null
}

dnsobs_start() {
  dg_init
  [ "$(dg_conf_get observe 1)" = "1" ] || return 0
  dnsobs_running && return 0
  if ! dnsobs_available; then
    /system/bin/log -t PrivacyShield "[域名] 无 tcpdump，跳过观察" 2>/dev/null
    return 1
  fi
  mkdir -p "$DG_DIR" 2>/dev/null
  touch "$DNS_CSV" 2>/dev/null
  setsid sh "$MODDIR/common/dnsd.sh" "$DNS_CSV" >/dev/null 2>&1 &
  pid=$!
  echo "$pid" > "$DNS_PID" 2>/dev/null
  sleep 2
  if dnsobs_running; then
    /system/bin/log -t PrivacyShield "[域名] 观察已启动 pid=$pid" 2>/dev/null
    return 0
  fi
  /system/bin/log -t PrivacyShield "[域名] 观察启动失败" 2>/dev/null
  return 1
}

dnsobs_rotate() {
  n=$(wc -l < "$DNS_CSV" 2>/dev/null)
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  if [ "$n" -gt "$DNS_MAX_LINES" ]; then
    tail -n $((DNS_MAX_LINES / 2)) "$DNS_CSV" > "$DNS_CSV.tmp" 2>/dev/null && mv "$DNS_CSV.tmp" "$DNS_CSV"
  fi
}

# 最近观察到的域名（按时间倒序去重）：输出 "epoch domain"
dnsobs_recent() {
  limit=${1:-30}
  [ -s "$DNS_CSV" ] || return 0
  awk -F, -v lim="$limit" '
    { last[$2] = $1 }
    END { for (d in last) printf "%s %s\n", last[d], d }
  ' "$DNS_CSV" | sort -rn | head -n "$limit"
}

# 输出：总查询数 去重域名数 今日查询数
dnsobs_stats() {
  [ -s "$DNS_CSV" ] || { echo "0 0 0"; return; }
  now=$(date +%s 2>/dev/null)
  awk -F, -v n="${now:-0}" '
    { tot++; u[$2] = 1; if ($1 + 0 >= n - 86400) today++ }
    END { c = 0; for (d in u) c++; printf "%d %d %d\n", tot, c, today }
  ' "$DNS_CSV"
}
