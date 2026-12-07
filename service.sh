#!/system/bin/sh
# ===== 隐私护盾 - 开机拦截主服务 =====
# 流程：等待开机 -> 检测防火墙 -> 循环拦截目标组件出站 + 限制采集权限 + 采样统计

MODDIR=${0%/*}
LOG_TAG="PrivacyShield"
COUNT_FILE="$MODDIR/count"
PIDFILE="$MODDIR/service.pid"

STATS_DIR="$MODDIR/stats"
SNAP="$STATS_DIR/snap"
TOTALS="$STATS_DIR/totals"
SAMPLES="$STATS_DIR/samples.csv"
SINCE="$STATS_DIR/since"

. "$MODDIR/common/config.sh"
. "$MODDIR/common/firewall.sh"

ps_log() { /system/bin/log -t "$LOG_TAG" "$1" 2>/dev/null; }

# ===== 单实例保护 =====
# 已有实例在跑就退出，避免两个采样器把计数翻倍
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

# 只有持有锁的实例才清理 pidfile（早期版本无条件删除，导致锁失效）
cleanup_pidfile() {
  if [ "$LOCKED" = "1" ]; then
    _cur=$(cat "$PIDFILE" 2>/dev/null)
    [ "$_cur" = "$$" ] && rm -f "$PIDFILE" 2>/dev/null
  fi
}
trap 'cleanup_pidfile' EXIT
trap 'exit 0' INT TERM HUP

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
    sleep 1
    i=$((i + 1))
  done
  sleep 8
}

# 读取某 UID 在 REJECT 规则上的 "包数 字节" 计数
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

# 采样：把 iptables 计数器相对上一次的增量落盘（规则重建归零时自动回退）
sample_stats() {
  mkdir -p "$STATS_DIR" 2>/dev/null
  [ -f "$SINCE" ] || date +%s > "$SINCE" 2>/dev/null
  now=$(date +%s 2>/dev/null)
  [ -z "$now" ] && return
  new="$SNAP.new"
  : > "$new" 2>/dev/null
  for pkg in $TARGET_PACKAGES; do
    uid=$(ps_get_uid "$pkg")
    case "$uid" in ''|*[!0-9]*) continue ;; esac

    a=$(ps_cnt4 "$uid"); set -- $a; p4=${1:-0}; y4=${2:-0}
    b=$(ps_cnt6 "$uid"); set -- $b; p6=${1:-0}; y6=${2:-0}
    echo "$uid $p4 $y4 $p6 $y6" >> "$new"

    curp=$((p4 + p6)); cury=$((y4 + y6))
    prev=$(grep -m1 "^$uid " "$SNAP" 2>/dev/null)
    if [ -n "$prev" ]; then
      set -- $prev
      q4=${2:-0}; z4=${3:-0}; q6=${4:-0}; z6=${5:-0}
      dp=$((curp - q4 - q6))
      db=$((cury - z4 - z6))
      [ "$dp" -lt 0 ] && dp=$curp
      [ "$db" -lt 0 ] && db=$cury
    else
      dp=$curp; db=$cury
    fi

    if [ "$dp" -gt 0 ] || [ "$db" -gt 0 ]; then
      echo "$now,$uid,$dp,$db" >> "$SAMPLES" 2>/dev/null
      ps_upd_totals "$uid" "$dp" "$db"
    fi
  done
  mv "$new" "$SNAP" 2>/dev/null

  n=$(wc -l < "$SAMPLES" 2>/dev/null)
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  if [ "$n" -gt 20000 ]; then
    tail -15000 "$SAMPLES" > "$SAMPLES.tmp" 2>/dev/null && mv "$SAMPLES.tmp" "$SAMPLES"
  fi
}

wait_boot
ps_fw_detect
ps_log "防火墙后端: $PS_FW, 守护间隔: ${GUARD_INTERVAL}s, pid=$$"

apply_once() {
  for pkg in $TARGET_PACKAGES; do
    if ! pm path "$pkg" >/dev/null 2>&1; then
      ps_log "跳过(未安装): $pkg"
      continue
    fi

    uid=$(ps_get_uid "$pkg")
    if [ -n "$uid" ]; then
      if [ "$PS_FW" != "none" ]; then
        ps_block_uid "$uid"
        rc=$?
        if [ "$rc" = "0" ]; then
          add_count
          ps_log "已拦截出站: $pkg (uid=$uid) 累计=$(cat "$COUNT_FILE" 2>/dev/null)"
        elif [ "$rc" = "2" ]; then
          ps_log "规则已存在: $pkg (uid=$uid)"
        elif [ "$rc" = "3" ]; then
          ps_log "跳过(共享系统UID): $pkg (uid=$uid)"
        else
          ps_log "拦截失败: $pkg (uid=$uid)"
        fi
      fi
    else
      ps_log "无法获取UID: $pkg"
    fi

    [ "$RESTRICT_APPOPS" = "1" ] && ps_restrict_appops "$pkg"

    if [ "$HARD_DISABLE" = "1" ]; then
      pm disable-user --user 0 "$pkg" >/dev/null 2>&1 && ps_log "已禁用: $pkg"
    fi
  done
}

apply_once
sample_stats
while true; do
  sleep "$GUARD_INTERVAL"
  apply_once
  sample_stats
done
