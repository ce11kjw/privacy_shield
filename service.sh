#!/system/bin/sh
# ===== 隐私护盾 - 主服务（快速自愈 + 自适应采样）=====
# 流程：等开机 -> 检测后端 -> 5s 快速校验规则 -> 60s 完整对齐 -> 自适应采样

MODDIR=${0%/*}
LOG_TAG="PrivacyShield"
COUNT_FILE="$MODDIR/count"
PIDFILE="$MODDIR/service.pid"

STATS_DIR="$MODDIR/stats"
SNAP="$STATS_DIR/snap"
TOTALS="$STATS_DIR/totals"
SAMPLES="$STATS_DIR/samples.csv"
SINCE="$STATS_DIR/since"
UIDS="$STATS_DIR/uids"
HEALTH="$STATS_DIR/health"

. "$MODDIR/common/config.sh"
. "$MODDIR/common/firewall.sh"
. "$MODDIR/common/domains.sh"
. "$MODDIR/common/dnsobs.sh"

ps_log() { /system/bin/log -t "$LOG_TAG" "$1" 2>/dev/null; }

# ---------- 单实例锁 ----------
LOCKED=0
if [ -f "$PIDFILE" ]; then
  _op=$(cat "$PIDFILE" 2>/dev/null)
  case "$_op" in ''|*[!0-9]*) ;; *)
    if [ "$_op" != "$$" ] && kill -0 "$_op" 2>/dev/null; then
      ps_log "已有实例 $_op 在跑，本实例退出"
      exit 0
    fi ;;
  esac
fi
echo $$ > "$PIDFILE" 2>/dev/null
LOCKED=1
cleanup_pidfile() {
  if [ "$LOCKED" = "1" ]; then
    _cur=$(cat "$PIDFILE" 2>/dev/null)
    [ "$_cur" = "$$" ] && rm -f "$PIDFILE" 2>/dev/null
  fi
}
trap 'cleanup_pidfile' EXIT
trap 'exit 0' INT TERM HUP

# ---------- 数据目录（写不进就降级）----------
stats_init() {
  mkdir -p "$STATS_DIR" 2>/dev/null
  if ! touch "$STATS_DIR/.w" 2>/dev/null; then
    STATS_DIR="/data/local/tmp/ps-stats"
    mkdir -p "$STATS_DIR" 2>/dev/null
    SNAP="$STATS_DIR/snap"; TOTALS="$STATS_DIR/totals"
    SAMPLES="$STATS_DIR/samples.csv"; SINCE="$STATS_DIR/since"
    UIDS="$STATS_DIR/uids"; HEALTH="$STATS_DIR/health"
    ps_log "模块目录不可写，统计降级到 $STATS_DIR"
  else
    rm -f "$STATS_DIR/.w"
  fi
}

add_count() {
  c=0
  [ -f "$COUNT_FILE" ] && c=$(cat "$COUNT_FILE" 2>/dev/null)
  case "$c" in ''|*[!0-9]*) c=0 ;; esac
  c=$((c + 1))
  echo "$c" > "$COUNT_FILE.tmp" 2>/dev/null && mv "$COUNT_FILE.tmp" "$COUNT_FILE" 2>/dev/null
}

wait_boot() {
  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ] && [ $i -lt 120 ]; do
    sleep 1; i=$((i + 1))
  done
  sleep 8
}

ps_cnt4() { iptables  -L OUTPUT -n -v 2>/dev/null | awk -v u="UID match $1 " 'index($0,u)>0 && index($0,"REJECT")>0 {print $1" "$2; exit}'; }
ps_cnt6() { ip6tables -L OUTPUT -n -v 2>/dev/null | awk -v u="UID match $1 " 'index($0,u)>0 && index($0,"REJECT")>0 {print $1" "$2; exit}'; }

ps_upd_totals() {
  u=$1; p=$2; b=$3
  line=$(grep -m1 "^$u " "$TOTALS" 2>/dev/null)
  if [ -n "$line" ]; then
    tp=$(echo "$line" | awk '{print $2+0}')
    tb=$(echo "$line" | awk '{print $3+0}')
    tp=$((tp + p)); tb=$((tb + b))
    awk -v u="$u" -v p="$tp" -v b="$tb" '$1==u{print u, p, b; next}{print}' "$TOTALS" > "$TOTALS.tmp" && mv "$TOTALS.tmp" "$TOTALS"
  else
    echo "$u $p $b" >> "$TOTALS"
  fi
}

# 采样；返回 0 = 本轮有流量（用于自适应间隔）
sample_stats() {
  [ -f "$SINCE" ] || date +%s > "$SINCE" 2>/dev/null
  now=$(date +%s 2>/dev/null)
  [ -z "$now" ] && return 1
  new="$SNAP.new"
  : > "$new" 2>/dev/null
  active=1
  while read -r pkg uid; do
    case "$uid" in ''|*[!0-9]*) continue ;; esac
    a=$(ps_cnt4 "$uid"); set -- $a; p4=${1:-0}; y4=${2:-0}
    b=$(ps_cnt6 "$uid"); set -- $b; p6=${1:-0}; y6=${2:-0}
    echo "$uid $p4 $y4 $p6 $y6" >> "$new"
    curp=$((p4 + p6)); cury=$((y4 + y6))
    prev=$(grep -m1 "^$uid " "$SNAP" 2>/dev/null)
    if [ -n "$prev" ]; then
      set -- $prev
      q4=${2:-0}; z4=${3:-0}; q6=${4:-0}; z6=${5:-0}
      dp=$((curp - q4 - q6)); db=$((cury - z4 - z6))
      [ "$dp" -lt 0 ] && dp=$curp
      [ "$db" -lt 0 ] && db=$cury
    else
      # 首次见到该 UID
      if [ "$COUNT_FROM_ZERO" = "1" ]; then
        dp=0; db=0
      else
        dp=$curp; db=$cury
      fi
    fi
    if [ "$dp" -gt 0 ] || [ "$db" -gt 0 ]; then
      echo "$now,$uid,$dp,$db" >> "$SAMPLES" 2>/dev/null
      ps_upd_totals "$uid" "$dp" "$db"
      active=0
    fi
  done < "$UIDS"
  mv "$new" "$SNAP" 2>/dev/null

  n=$(wc -l < "$SAMPLES" 2>/dev/null)
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  [ "$n" -gt 20000 ] && { tail -15000 "$SAMPLES" > "$SAMPLES.tmp" 2>/dev/null && mv "$SAMPLES.tmp" "$SAMPLES"; }
  return $active
}

health_write() {
  printf 'last_ok=%s\nlast_fix=%s\nmissing_since=%s\nstats_dir=%s\n' \
    "$LAST_OK" "$LAST_FIX" "$MISSING_SINCE" "$STATS_DIR" > "$HEALTH" 2>/dev/null
}

# ---------- 完整对齐（60s）：安装状态 / UID / 规则 / appops / 禁用 ----------
apply_full() {
  : > "$UIDS.new"
  missing=0
  for pkg in $TARGET_PACKAGES; do
    if ! pm path "$pkg" >/dev/null 2>&1; then
      ps_log "跳过(未安装): $pkg"
      continue
    fi
    uid=$(ps_get_uid "$pkg")
    case "$uid" in ''|*[!0-9]*) ps_log "无法获取UID: $pkg"; continue ;; esac
    echo "$pkg $uid" >> "$UIDS.new"

    if [ "$PS_FW" != "none" ]; then
      ps_block_uid "$uid"
      rc=$?
      if [ "$rc" = "0" ]; then
        add_count
        ps_log "已拦截: $pkg (uid=$uid)"
      elif [ "$rc" = "1" ]; then
        ps_log "拦截失败: $pkg (uid=$uid)"; missing=1
      elif [ "$rc" = "3" ]; then
        ps_log "跳过(共享系统UID): $pkg (uid=$uid)"
      fi
    fi
    [ "$RESTRICT_APPOPS" = "1" ] && ps_restrict_appops "$pkg"
    if [ "$HARD_DISABLE" = "1" ]; then
      pm disable-user --user 0 "$pkg" >/dev/null 2>&1 && ps_log "已禁用: $pkg"
    fi
  done
  mv "$UIDS.new" "$UIDS" 2>/dev/null
  dg_mount >/dev/null 2>&1
  dnsobs_running || dnsobs_start >/dev/null 2>&1
  ps_hosts_apply
  return $missing
}

# ---------- 快速自愈（5s）：只校验 REJECT 是否还在 ----------
fast_check() {
  now=$(date +%s 2>/dev/null)
  [ -z "$now" ] && return
  missing=0
  while read -r pkg uid; do
    case "$uid" in ''|*[!0-9]*) continue ;; esac
    [ "$uid" -lt "$GUARD_UID_MIN" ] && continue
    if ! ps_rule_present "$uid"; then
      missing=1
      ps_block_uid "$uid" >/dev/null 2>&1
      ps_log "自愈补规则: $pkg (uid=$uid)"
      LAST_FIX=$(date +%s 2>/dev/null)
    fi
  done < "$UIDS"
  if [ "$missing" = "0" ]; then
    LAST_OK=$now
    MISSING_SINCE=0
  else
    [ "$MISSING_SINCE" = "0" ] && MISSING_SINCE=$now
  fi
  health_write
}

PS_UID_NO_CACHE=1    # 服务自己刷新缓存，必须读真实值
export PS_UID_NO_CACHE

wait_boot
stats_init
ps_fw_detect
ps_log "启动 pid=$$ 后端=$PS_FW 快检=${FAST_CHECK_INTERVAL}s 采样=${ACTIVE_SAMPLE_INTERVAL}/${IDLE_SAMPLE_INTERVAL}s"

# 拦截范围（BLOCK_PORTS）变更时先清掉旧规则，避免新旧形态并存
if true; then
  _old_ports=$(cat "$STATS_DIR/ports" 2>/dev/null)
  if [ "$_old_ports" != "$BLOCK_PORTS" ]; then
    if [ -f "$UIDS" ]; then
      while read -r _p _u; do ps_clean_uid "$_u"; done < "$UIDS"
    fi
    ps_log "拦截范围变更($_old_ports -> $BLOCK_PORTS)，已清理旧规则"
  fi
fi
echo "$BLOCK_PORTS" > "$STATS_DIR/ports" 2>/dev/null

# 退役目标：配置里已经不存在的包，把上一轮留下的 REJECT 一并清掉。
# 面板的「移除」按钮自己会清，但手改 config.sh、升级覆盖配置这些路径不会 ——
# 少了这一步，删掉的目标在 iptables 里会一直拦着，直到重启或卸载。
if [ -f "$UIDS" ]; then
  while read -r _rp _ru; do
    [ -z "$_rp" ] && continue
    if ! printf '%s\n' $TARGET_PACKAGES | grep -qxF "$_rp"; then
      ps_clean_uid "$_ru"
      ps_log "已清理退役目标: $_rp (uid=$_ru)"
    fi
  done < "$UIDS"
fi

LAST_OK=0; LAST_FIX=0; MISSING_SINCE=0
dg_init
dg_build >/dev/null 2>&1
dnsobs_start >/dev/null 2>&1

apply_full
[ -f "$UIDS" ] || : > "$UIDS"
sample_stats

now=$(date +%s 2>/dev/null); [ -z "$now" ] && now=0
NEXT_FULL=$((now + GUARD_INTERVAL))
NEXT_SAMPLE=$((now + ACTIVE_SAMPLE_INTERVAL))
fast_check

while true; do
  sleep "$FAST_CHECK_INTERVAL"
  now=$(date +%s 2>/dev/null); [ -z "$now" ] && continue

  fast_check

  if [ "$now" -ge "$NEXT_FULL" ]; then
    apply_full
    NEXT_FULL=$((now + GUARD_INTERVAL))
  fi

  if [ "$now" -ge "$NEXT_SAMPLE" ]; then
    sample_stats
    if [ $? -eq 0 ]; then
      NEXT_SAMPLE=$((now + ACTIVE_SAMPLE_INTERVAL))
    else
      NEXT_SAMPLE=$((now + IDLE_SAMPLE_INTERVAL))
    fi
  fi
done
