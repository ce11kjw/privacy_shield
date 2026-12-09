#!/system/bin/sh
# ===== 域名层 API（供面板与 api.sh 调用）=====
MODDIR=${0%/*}
MODDIR=${MODDIR%/common}
DG_DIR="$MODDIR/domains"

. "$MODDIR/common/domains.sh" 2>/dev/null
. "$MODDIR/common/dnsobs.sh" 2>/dev/null

jesc2() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

d_ok() { printf '{"ok":true,"msg":"%s"}\n' "$(jesc2 "$1")"; }
d_err() { printf '{"ok":false,"msg":"%s"}\n' "$(jesc2 "$1")"; }

d_status() {
  dg_init
  base=$(dg_status)
  # 观察统计
  set -- $(dnsobs_stats); dt=${1:-0}; du=${2:-0}; dd=${3:-0}
  obs_conf=$(dg_conf_get observe 1)
  obs_run=0; dnsobs_running && obs_run=1
  bc=0; [ -f "$BLOCK_LIST" ] && bc=$(grep -cvE '^[[:space:]]*(#|$)' "$BLOCK_LIST" 2>/dev/null)
  ac=0; [ -f "$ALLOW_LIST" ] && ac=$(grep -cvE '^[[:space:]]*(#|$)' "$ALLOW_LIST" 2>/dev/null)
  case "$bc" in ''|*[!0-9]*) bc=0 ;; esac
  case "$ac" in ''|*[!0-9]*) ac=0 ;; esac
  printf '{"ok":true,"engine":%s,"observe":{"enabled":%s,"running":%s,"total":%s,"unique":%s,"today":%s},"custom":{"block":%s,"allow":%s},"tcpdump":%s}\n' \
    "$base" "$obs_conf" "$obs_run" "$dt" "$du" "$dd" "$bc" "$ac" \
    "$(dnsobs_available && echo 1 || echo 0)"
}

cmd="$1"; shift
case "$cmd" in
  status)  d_status ;;
  update)
    src="${1:-all}"
    dg_update "$src" >/dev/null 2>&1
    d_ok "规则已更新"
    ;;
  block)
    [ -z "$1" ] && { d_err "域名不能为空"; exit 0; }
    dg_add_block "$1" >/dev/null 2>&1
    d_ok "已封禁 $1"
    ;;
  allow)
    [ -z "$1" ] && { d_err "域名不能为空"; exit 0; }
    dg_add_allow "$1" >/dev/null 2>&1
    d_ok "已放行 $1"
    ;;
  unblock)
    [ -z "$1" ] && { d_err "域名不能为空"; exit 0; }
    dg_remove_rule "$1" >/dev/null 2>&1
    d_ok "已移除规则 $1"
    ;;
  check)
    [ -z "$1" ] && { d_err "域名不能为空"; exit 0; }
    printf '{"ok":true,"domain":"%s","state":"%s"}\n' "$(jesc2 "$1")" "$(dg_check "$1")"
    ;;
  toggle)
    v="${1:-0}"
    dg_conf_set enabled "$v"
    dg_build >/dev/null 2>&1
    # 热生效：开启要立刻挂载，关闭要立刻卸载（dg_mount 内部双向处理）
    dg_mount >/dev/null 2>&1
    d_ok "域名层已$([ "$v" = "1" ] && echo 启用 || echo 关闭)并即时生效"
    ;;
  observe)
    v="${1:-0}"
    dg_conf_set observe "$v"
    if [ "$v" = "1" ]; then dnsobs_start >/dev/null 2>&1; d_ok "观察已开启"; else dnsobs_stop >/dev/null 2>&1; d_ok "观察已关闭"; fi
    ;;
  rebuild)
    dg_build >/dev/null 2>&1
    dg_mount >/dev/null 2>&1
    d_ok "hosts 已重建并重新挂载"
    ;;
  recent)
    n="${1:-30}"
    body=""
    sep=""
    if [ -s "$DNS_CSV" ]; then
      dnsobs_recent "$n" | while read -r ts dom; do
        st="unknown"
        [ -f "$ALLOW_LIST" ] && grep -qxF "$dom" "$ALLOW_LIST" 2>/dev/null && st="allowed"
        [ "$st" = "unknown" ] && [ -f "$HOSTS_OUT" ] && grep -qF " $dom" "$HOSTS_OUT" 2>/dev/null && st="blocked"
        printf '{"t":%s,"domain":"%s","state":"%s"}\n' "$ts" "$(jesc2 "$dom")" "$st"
      done | awk '{printf "%s%s", (NR>1?",":""), $0}' | { read -r b; printf '{"ok":true,"recent":[%s]}\n' "$b"; }
    else
      echo '{"ok":true,"recent":[]}'
    fi
    ;;
  sources)
    cat "$SRC_CONF" 2>/dev/null | awk -F'|' '{printf "%s{\"id\":\"%s\",\"name\":\"%s\",\"url\":\"%s\",\"enabled\":%s}", (NR>1?",":""), $1, $2, $3, $4}' | { read -r b; printf '{"ok":true,"sources":[%s]}\n' "$b"; }
    ;;
  togglesrc)
    id="$1"; v="$2"
    [ -z "$id" ] && { d_err "缺少源 id"; exit 0; }
    awk -F'|' -v OFS='|' -v s="$id" -v v="$v" '{ if ($1==s) $4=v; print }' "$SRC_CONF" > "$SRC_CONF.tmp" && mv "$SRC_CONF.tmp" "$SRC_CONF"
    dg_build >/dev/null 2>&1
    d_ok "源 $id 已$([ "$v" = "1" ] && echo 启用 || echo 关闭)"
    ;;
  *)
    printf '{"ok":false,"msg":"用法: domapi.sh status|update|block|allow|unblock|check|toggle|observe|rebuild|recent|sources|togglesrc"}\n'
    ;;
esac
