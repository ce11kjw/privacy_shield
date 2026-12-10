#!/system/bin/sh
# ===== 隐私护盾 - WebUI 后端 API v3 =====
# api.sh status | series [24h|7d|30d] | events | export | set k v | add pkg | remove pkg | apply | reload | rules | logs

MODDIR=${0%/*}
MODDIR=${MODDIR%/common}
CFG="$MODDIR/common/config.sh"
[ -f "$CFG" ] && . "$CFG"

. "$MODDIR/common/firewall.sh" 2>/dev/null

STATS_DIR="$MODDIR/stats"
HEALTH="$STATS_DIR/health"
SAMPLES="$STATS_DIR/samples.csv"
TOTALS="$STATS_DIR/totals"
SINCE="$STATS_DIR/since"
UIDS="$STATS_DIR/uids"

GUARD_UID_MIN=10000

jesc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

is_installed() { pm path "$1" >/dev/null 2>&1 && echo 1 || echo 0; }
have4() { iptables  -C OUTPUT -m owner --uid-owner "$1" $(ps_rule_spec) -j REJECT >/dev/null 2>&1 && echo 1 || echo 0; }
have6() { ip6tables -C OUTPUT -m owner --uid-owner "$1" $(ps_rule_spec) -j REJECT >/dev/null 2>&1 && echo 1 || echo 0; }
cur4() { iptables  -L OUTPUT -n -v 2>/dev/null | awk -v u="UID match $1 " 'index($0,u)>0 && index($0,"REJECT")>0 {print $1" "$2; exit}'; }
cur6() { ip6tables -L OUTPUT -n -v 2>/dev/null | awk -v u="UID match $1 " 'index($0,u)>0 && index($0,"REJECT")>0 {print $1" "$2; exit}'; }

svc_pid() {
  # 面板每次刷新都要问一次"守护还活着吗"。ps -A 是全进程枚举，在低端机上要几十毫秒；
  # pidfile + kill -0 是两次系统调用，快一个量级。
  _p=$(cat "$MODDIR/service.pid" 2>/dev/null)
  case "$_p" in
    ''|*[!0-9]*) ps -A -o PID,ARGS 2>/dev/null | grep 'privacy_shield/servic[e].sh' | awk '{print $1}' | head -1 ;;
    *) kill -0 "$_p" 2>/dev/null && echo "$_p" ;;
  esac
}

clean_uid() { ps_clean_uid "$1" 2>/dev/null; }

do_reload() {
  _old=$(svc_pid)
  [ -n "$_old" ] && kill "$_old" 2>/dev/null
  [ -n "$_old" ] && sleep 1 && kill -9 "$_old" 2>/dev/null
  sleep 1
  setsid sh "$MODDIR/service.sh" >/dev/null 2>&1 &
}

# 每个 UID 的：最后采样时间 / 近 24h 活跃分钟数
uid_stats_map() {
  [ -s "$SAMPLES" ] || return 0
  awk -F, -v n="$1" '
    { last[$2]=$1; k=$2" "int($1/60); if(!s[k]++){ if($1>=n-86400) c[$2]++ } }
    END { for(u in last) printf "%s %s %s\n", u, last[u], c[u]+0 }
  ' "$SAMPLES"
}

load_health() {
  HEALTH_LAST_OK=0; HEALTH_LAST_FIX=0; HEALTH_MISSING=0; HEALTH_DIR="$STATS_DIR"
  [ -f "$HEALTH" ] || return 0
  while IFS='=' read -r k v; do
    case "$k" in
      last_ok) HEALTH_LAST_OK=$v ;;
      last_fix) HEALTH_LAST_FIX=$v ;;
      missing_since) HEALTH_MISSING=$v ;;
      stats_dir) HEALTH_DIR=$v ;;
    esac
  done < "$HEALTH"
}

cmd_status() {
  NOW=$(date +%s 2>/dev/null); case "$NOW" in ''|*[!0-9]*) NOW=0 ;; esac
  load_health

  cnt=0; [ -f "$MODDIR/count" ] && cnt=$(cat "$MODDIR/count" 2>/dev/null)
  case "$cnt" in ''|*[!0-9]*) cnt=0 ;; esac
  since=0; [ -f "$SINCE" ] && since=$(cat "$SINCE" 2>/dev/null)
  case "$since" in ''|*[!0-9]*) since=0 ;; esac

  totp=0; totb=0
  if [ -f "$TOTALS" ]; then
    set -- $(awk '{p+=$2; b+=$3} END{print p+0, b+0}' "$TOTALS" 2>/dev/null)
    totp=${1:-0}; totb=${2:-0}
  fi

  win_sum() {
    if [ -s "$SAMPLES" ]; then
      awk -F, -v n="$NOW" -v w="$1" '{t=$1+0; if(t>=n-w){p+=$3+0; b+=$4+0}} END{print p+0, b+0}' "$SAMPLES"
    else
      echo "0 0"
    fi
  }
  set -- $(win_sum 600);  w10p=$1; w10b=$2
  set -- $(win_sum 3600); w60p=$1; w60b=$2


  pid=$(svc_pid)
  [ -n "$pid" ] && pidjson="\"$pid\"" || pidjson="null"
  fw=$(cat "$STATS_DIR/fw" 2>/dev/null)
  if [ -z "$fw" ]; then
    ps_fw_detect >/dev/null 2>&1; fw="$PS_FW"
    echo "$fw" > "$STATS_DIR/fw" 2>/dev/null
  fi

  # 只取"哪些 UID 有规则"。用 -S 而不是 -L -v：
  # -L -v 要把每条规则格式化并统计计数，规则一多就慢；面板也没用 cur_pkts。
  SNAP4="/data/local/tmp/_ps_snap4.$$"
  SNAP6="/data/local/tmp/_ps_snap6.$$"
  iptables  -S OUTPUT 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="--uid-owner"){print $(i+1); break}}' > "$SNAP4" 2>/dev/null
  ip6tables -S OUTPUT 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="--uid-owner"){print $(i+1); break}}' > "$SNAP6" 2>/dev/null

  t=$(TARGETS="$TARGET_PACKAGES" awk -v now="$NOW" -v guardmin="$GUARD_UID_MIN" '
    FILENAME ~ /\/uids$/ { uidc[$1]=$2; next }
    FILENAME ~ /\/totals$/ { acc[$1]=$2; accb[$1]=$3; next }
    FILENAME ~ /_ps_snap4/ { s4[$1]=1; next }
    FILENAME ~ /_ps_snap6/ { s6[$1]=1; next }
    FILENAME ~ /samples\.csv$/ {
      c = split($0, F, ",")
      if (c >= 2) {
        last[F[2]] = F[1]
        k = F[2] " " int(F[1]/60)
        if (!(k in seen)) { seen[k]=1; if (F[1]+0 >= now-86400) am[F[2]]++ }
      }
      next
    }
    END {
      n=split(ENVIRON["TARGETS"], T, " "); out=""
      for (i=1;i<=n;i++) {
        p=T[i]; u=uidc[p]; inst=0; g=0; r4=0; r6=0; cp=0; cb=0; ap=0; ab=0; lt=0; amn=0
        if (p in uidc) inst=1
        if (u != "" && u ~ /^[0-9]+$/) {
          if (u+0 < guardmin) g=1
          if (u in s4) r4=1
          if (u in s6) r6=1
          if (u in acc) { ap=acc[u]+0; ab=accb[u]+0 }
          if (u in last) lt=last[u]+0
          if (u in am) amn=am[u]+0
        }
        out = out (i>1?",":"") "{\"pkg\":\"" p "\",\"uid\":\"" u "\",\"installed\":" inst ",\"guard\":" g ",\"rule4\":" r4 ",\"rule6\":" r6 ",\"cur_pkts\":" cp ",\"cur_bytes\":" cb ",\"acc_pkts\":" ap ",\"acc_bytes\":" ab ",\"last_t\":" lt ",\"active_min\":" amn "}"
      }
      printf "%s", out
    }
  ' "$MODDIR/stats/uids" "$TOTALS" "$SNAP4" "$SNAP6" "$SAMPLES" 2>/dev/null)

  rm -f "$SNAP4" "$SNAP6" 2>/dev/null
  miss_bad=0
  [ "$HEALTH_MISSING" != "0" ] && [ -n "$HEALTH_MISSING" ] && miss_bad=$(( NOW - HEALTH_MISSING ))
  [ "$miss_bad" -lt 0 ] && miss_bad=0

  printf '{"ok":true,"fw":"%s","pid":%s,"builds":%s,"since":%s,"now":%s,"interval":%s,"fast":%s,"active_iv":%s,"idle_iv":%s,"ports":"%s","count_from_zero":%s,"domain_block":%s,"lan_allow":%s,"restrict_appops":%s,"restrict_location":%s,"hard_disable":%s,"alert":{"missing_sec":%s,"alert_after":%s,"last_ok":%s,"last_fix":%s},"stats_dir":"%s","totals":{"pkts":%s,"bytes":%s},"win10":{"pkts":%s,"bytes":%s},"win60":{"pkts":%s,"bytes":%s},"targets":[%s]}\n' \
    "$fw" "$pidjson" "$cnt" "$since" "$NOW" "${GUARD_INTERVAL:-60}" "${FAST_CHECK_INTERVAL:-5}" "${ACTIVE_SAMPLE_INTERVAL:-15}" "${IDLE_SAMPLE_INTERVAL:-120}" "$(jesc "$BLOCK_PORTS")" "${COUNT_FROM_ZERO:-1}" "${DOMAIN_BLOCK:-0}" "${LAN_ALLOW:-1}" "${RESTRICT_APPOPS:-1}" "${RESTRICT_LOCATION:-1}" "${HARD_DISABLE:-0}" \
    "$miss_bad" "${ALERT_AFTER:-120}" "${HEALTH_LAST_OK:-0}" "${HEALTH_LAST_FIX:-0}" "$(jesc "$HEALTH_DIR")" \
    "$totp" "$totb" "$w10p" "$w10b" "$w60p" "$w60b" "$t"
}

# 趋势：24h 按小时，7d/30d 按天
cmd_series() {
  rng="${1:-24h}"
  now=$(date +%s 2>/dev/null); [ -z "$now" ] && now=0
  case "$rng" in
    7d)  span=$((86400*7));  step=86400 ;;
    30d) span=$((86400*30)); step=86400 ;;
    *)   span=86400;         step=3600  ;;
  esac
  start=$((now - span)); start=$((start - start % step))
  buckets=$((span / step))
  if [ -s "$SAMPLES" ]; then
    awk -F, -v s="$start" -v st="$step" -v nb="$buckets" '
      BEGIN{for(i=0;i<nb;i++){p[i]=0;b[i]=0}}
      {t=$1+0; if(t>=s){k=int((t-s)/st); if(k>=0&&k<nb){p[k]+=$3+0; b[k]+=$4+0}}}
      END{for(i=0;i<nb;i++) printf "%d %d %d\n", s+i*st, p[i], b[i]}
    ' "$SAMPLES"
  else
    i=0; while [ $i -lt "$buckets" ]; do echo "$((start + i*step)) 0 0"; i=$((i+1)); done
  fi | awk '{printf "%s{\"t\":%s,\"pkts\":%s,\"bytes\":%s}", (NR>1?",":""), $1, $2, $3}' | \
    { read -r body; printf '{"ok":true,"range":"%s","step":%s,"points":[%s],"hours":[%s]}\n' "$rng" "$step" "$body" "$body"; }
}

# 事件：把同一 UID 相邻采样合并成"一次事件"
cmd_events() {
  # 一次 awk 建 uid->pkg 映射，替掉"每个包跑一次 ps_get_uid"
  map=$(awk 'NF>=2{printf "%s:%s;", $2, $1}' "$UIDS" 2>/dev/null)
  if [ -z "$map" ]; then
    for pkg in $TARGET_PACKAGES; do
      u=$(ps_get_uid "$pkg")
      case "$u" in ''|*[!0-9]*) continue ;; esac
      map="$map$u:$pkg;"
    done
  fi
  if [ -s "$SAMPLES" ]; then
    tail -400 "$SAMPLES" | awk -F, -v m="$map" '
      BEGIN{
        n=split(m, arr, ";"); for(i=1;i<=n;i++){split(arr[i], kv, ":"); name[kv[1]]=kv[2]}
        cnt=0
      }
      {
        t=$1+0; u=$2+0; p=$3+0; b=$4+0
        if (u==pu && t-pt<=180) { ep=t; sp+=p; sb+=b; ns++ }
        else {
          if (pu!="") { out[++cnt]=sprintf("%s,%s,%s,%s,%s,%s", ps, ep, pu, sp, sb, ns) }
          ps=t; ep=t; pu=u; sp=p; sb=b; ns=1
        }
        pt=t
      }
      END{
        if (pu!="") out[++cnt]=sprintf("%s,%s,%s,%s,%s,%s", ps, ep, pu, sp, sb, ns)
        printed=0
        for(i=cnt;i>=1 && printed<12;i--){
          split(out[i], f, ",")
          nm=name[f[3]]; if(nm=="") nm="uid:" f[3]
          printf "%s{\"t\":%s,\"t_end\":%s,\"uid\":%s,\"pkg\":\"%s\",\"pkts\":%s,\"bytes\":%s,\"samples\":%s}", (printed++?",":""), f[1], f[2], f[3], nm, f[4], f[5], f[6]
        }
      }' | { read -r body; printf '{"ok":true,"events":[%s]}\n' "$body"; }
  else
    echo '{"ok":true,"events":[]}'
  fi
}

# 导出 samples.csv 到 Download（root 写 /sdcard 可能假成功，靠大小校验兜底）
cmd_export() {
  [ -f "$SAMPLES" ] || { echo '{"ok":false,"msg":"还没有采样数据"}'; return 1; }
  ts=$(date +%Y%m%d-%H%M%S 2>/dev/null)
  name="privacy_shield-samples-$ts.csv"
  osz=$(stat -c %s "$SAMPLES" 2>/dev/null)
  cp "$SAMPLES" "/sdcard/Download/$name" 2>/dev/null
  sz=$(stat -c %s "/sdcard/Download/$name" 2>/dev/null)
  if [ -n "$sz" ] && [ "$sz" = "$osz" ]; then
    echo "{\"ok\":true,\"path\":\"/sdcard/Download/$name\",\"size\":$osz}"
    return 0
  fi
  mkdir -p "$MODDIR/export" 2>/dev/null
  cp "$SAMPLES" "$MODDIR/export/$name" 2>/dev/null
  sz2=$(stat -c %s "$MODDIR/export/$name" 2>/dev/null)
  if [ -n "$sz2" ] && [ "$sz2" = "$osz" ]; then
    echo "{\"ok\":true,\"path\":\"$MODDIR/export/$name\",\"size\":$osz,\"fallback\":true}"
  else
    echo '{"ok":false,"msg":"导出失败：写入被拒绝"}'
  fi
}

cmd_set() {
  key=$1; shift
  val="$*"
  case "$key" in
    LAN_ALLOW|RESTRICT_APPOPS|RESTRICT_LOCATION|HARD_DISABLE|DOMAIN_BLOCK|COUNT_FROM_ZERO|GUARD_INTERVAL|FAST_CHECK_INTERVAL|ACTIVE_SAMPLE_INTERVAL|IDLE_SAMPLE_INTERVAL|ALERT_AFTER)
      case "$val" in ''|*[!0-9]*) echo '{"ok":false,"msg":"值必须是数字"}'; return 1 ;; esac ;;
    BLOCK_PORTS)
      # 空值 = 恢复全协议拦截，必须允许；非空时只准数字与逗号
      if [ -n "$val" ]; then
        case "$val" in *[!0-9,]*) echo '{"ok":false,"msg":"端口格式：443,80 或留空"}'; return 1 ;; esac
      fi ;;
    *) echo '{"ok":false,"msg":"非法配置项"}'; return 1 ;;
  esac
  sed -i "s|^$key=.*|$key=\"$val\"|" "$CFG" || { echo '{"ok":false,"msg":"写入失败"}'; return 1; }

  case "$key" in
    GUARD_INTERVAL|FAST_CHECK_INTERVAL|ACTIVE_SAMPLE_INTERVAL|IDLE_SAMPLE_INTERVAL|ALERT_AFTER)
      # 这几个是守护进程启动时读进循环变量的，必须重启进程才换得掉
      do_reload
      echo "{\"ok\":true,\"msg\":\"$key=$val 已保存并重载\"}" ;;
    *)
      # 开关 / 端口 / 域名层：apply 会把规则、appops、禁用、hosts 对齐到新配置，
      # 不需要 kill 进程，也就没有那 2 秒白屏
      cmd_apply >/dev/null 2>&1
      echo "{\"ok\":true,\"msg\":\"$key=$val 已生效\"}" ;;
  esac
}

cmd_add() {
  pkg=$1
  [ -z "$pkg" ] && { echo '{"ok":false,"msg":"包名不能为空"}'; return 1; }
  echo "$pkg" | grep -qE '^[a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+$' || { echo '{"ok":false,"msg":"包名格式不正确"}'; return 1; }
  [ "$(is_installed "$pkg")" = "0" ] && { echo '{"ok":false,"msg":"该包未安装"}'; return 1; }
  for p in $TARGET_PACKAGES; do [ "$p" = "$pkg" ] && { echo '{"ok":false,"msg":"已在拦截列表中"}'; return 1; }; done
  u=$(ps_get_uid "$pkg")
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
  u=$(ps_get_uid "$pkg")
  [ -n "$u" ] && clean_uid "$u"
  do_reload
  echo "{\"ok\":true,\"msg\":\"已移除 $pkg 并清除其拦截规则\"}"
}

# ===== 热重载：不重启手机、也不重启守护进程 =====
# 面板上每拨一个开关都调它。原则：能在用户态对齐的，就不该让用户去重启。
#   · 规则：按 TARGET_PACKAGES 重建，退役目标连带清掉
#   · appops / 定位：双向（开了设，关了还原成 default）
#   · 激进禁用：只恢复"我们禁过的"，不碰用户手动禁用的包
#   · 域名层：enabled=1 重建并挂载，=0 卸载（dg_mount 内部双向）
#   · 观察进程：跟着 observe 开关起停
cmd_apply() {
  # dash 不接受 "cmd || func() {...}" 这种写法，用 if 包一层（CI 上是 sh -n = dash）
  if ! command -v ps_log >/dev/null 2>&1; then
    ps_log() { /system/bin/log -t PrivacyShield "$1" 2>/dev/null; }
  fi

  ps_fw_detect >/dev/null 2>&1

  # 1) 域名层
  if [ -f "$MODDIR/common/domains.sh" ]; then
    . "$MODDIR/common/domains.sh" 2>/dev/null
    . "$MODDIR/common/dnsobs.sh" 2>/dev/null
    dg_init 2>/dev/null
    [ "$DOMAIN_BLOCK" = "1" ] && dg_build >/dev/null 2>&1
    dg_mount >/dev/null 2>&1
    if [ "$(dg_conf_get observe 1 2>/dev/null)" = "1" ]; then
      dnsobs_start >/dev/null 2>&1
    else
      dnsobs_stop >/dev/null 2>&1
    fi
  fi

  # 2) 在册目标：规则 / appops / 定位 / 禁用 全部对齐
  ok=0; fail=0
  for pkg in $TARGET_PACKAGES; do
    pm path "$pkg" >/dev/null 2>&1 || continue
    ps_apply_one "$pkg" >/dev/null 2>&1
    case $? in
      0) ok=$((ok + 1)) ;;
      1) fail=$((fail + 1)) ;;
    esac
  done

  # 3) 已从配置里删掉的目标：规则回滚 + 禁用状态恢复
  if [ -f "$UIDS" ]; then
    while read -r _p _u; do
      [ -z "$_p" ] && continue
      if ! printf '%s\n' $TARGET_PACKAGES | grep -qxF "$_p"; then
        ps_clean_uid "$_u"
        if ps_disabled_has "$_p"; then
          pm enable --user 0 "$_p" >/dev/null 2>&1 && ps_disabled_unmark "$_p"
          ps_log "已恢复被移除目标的启用状态: $_p"
        fi
      fi
    done < "$UIDS"
  fi

  msg="已热重载：${ok} 个目标生效"
  [ "$fail" -gt 0 ] && msg="$msg，${fail} 个失败"
  [ "$DOMAIN_BLOCK" = "1" ] && msg="$msg，hosts 已挂载"
  printf '{"ok":true,"msg":"%s"}\n' "$(jesc "$msg")"
}

# ===== 一次 exec 返回面板需要的全部数据 =====
# 面板原来要开 4 个 sh 进程（status / series / events / dom status），
# 每次刷新等于 4 次 fork + 4 次 source 脚本。合并成一次，冷启动开销只付一遍。
cmd_dump() {
  rng="${1:-24h}"
  st=$(cmd_status)
  se=$(cmd_series "$rng")
  ev=$(cmd_events)
  dm=$(sh "$MODDIR/common/domapi.sh" status 2>/dev/null)
  # 任一段为空都会拼出非法 JSON，前端整块就废了 —— 兜底成空对象
  if [ -z "$st" ]; then st='{"ok":false}'; fi
  if [ -z "$se" ]; then se='{"ok":true,"points":[]}'; fi
  if [ -z "$ev" ]; then ev='{"ok":true,"events":[]}'; fi
  if [ -z "$dm" ]; then dm='{"ok":false}'; fi
  printf '{"ok":true,"status":%s,"series":%s,"events":%s,"dom":%s}\n' "$st" "$se" "$ev" "$dm"
}

cmd_rules() {
  echo "===== iptables OUTPUT ====="
  iptables -L OUTPUT -n -v --line-numbers 2>&1 | grep -E 'REJECT|UID match|Chain OUTPUT'
  echo
  echo "===== ip6tables OUTPUT ====="
  ip6tables -L OUTPUT -n -v --line-numbers 2>&1 | grep -E 'REJECT|UID match|Chain OUTPUT'
  echo
  echo "===== hosts 域名层 ====="
  mount 2>/dev/null | grep hosts || echo "（未启用）"
}

cmd_logs() { /system/bin/logcat -d -s PrivacyShield 2>/dev/null | tail -40; }

case "$1" in
  status) cmd_status ;;
  series) cmd_series "$2" ;;
  events) cmd_events ;;
  export) cmd_export ;;
  set)    shift; cmd_set "$@" ;;
  add)    cmd_add "$2" ;;
  remove) cmd_remove "$2" ;;
  apply)  cmd_apply ;;
  dump)   cmd_dump "$2" ;;
  reload) do_reload; echo '{"ok":true,"msg":"服务已重载"}' ;;
  rules)  cmd_rules ;;
  logs)   cmd_logs ;;
  domain) ps_domain_json ;;
  dom)    shift; sh "$MODDIR/common/domapi.sh" "$@" ;;
  *) echo '{"ok":false,"msg":"用法: api.sh status|series [24h|7d|30d]|events|export|set|add|remove|apply|dump|reload|rules|logs"}' ;;
esac
