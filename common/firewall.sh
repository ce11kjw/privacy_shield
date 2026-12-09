#!/system/bin/sh
# ===== 防火墙函数库（iptables / ip6tables / nftables 自适应）=====

PS_NFT_TABLE="ps_filter"

# 本地/局域网/P2P 放行网段（小米互传、屏幕流转、Wi-Fi Direct 走这些地址）
LAN_NETS="10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 224.0.0.0/4"
LAN_NETS6="fe80::/10 ff00::/8"

GUARD_UID_MIN=10000

ps_get_uid() {
  pkg=$1
  uid=""
  # 缓存优先（service 每次完整对齐会刷新），可用 PS_UID_NO_CACHE=1 绕过
  if [ "${PS_UID_NO_CACHE:-0}" != "1" ] && [ -f "$MODDIR/stats/uids" ]; then
    uid=$(awk -v p="$pkg" '$1==p{print $2; exit}' "$MODDIR/stats/uids" 2>/dev/null)
  fi
  if [ -z "$uid" ]; then
    line=$(dumpsys package "$pkg" 2>/dev/null | grep -m1 "userId=")
    [ -n "$line" ] && uid=$(echo "$line" | sed 's/.*userId=\([0-9]*\).*/\1/')
  fi
  if [ -z "$uid" ]; then
    p=$(pm list packages -U "$pkg" 2>/dev/null | head -1)
    [ -n "$p" ] && uid=$(echo "$p" | sed 's/.*uid://')
  fi
  echo "$uid"
}

ps_fw_detect() {
  if command -v iptables >/dev/null 2>&1 && iptables -L OUTPUT -n >/dev/null 2>&1; then
    PS_FW="iptables"
  elif command -v nft >/dev/null 2>&1; then
    PS_FW="nft"
  else
    PS_FW="none"
  fi
}

ps_nft_init() {
  nft list table inet "$PS_NFT_TABLE" >/dev/null 2>&1 && return 0
  nft add table inet "$PS_NFT_TABLE" 2>/dev/null || return 1
  nft add chain inet "$PS_NFT_TABLE" output '{ type filter hook output priority 0; policy accept; }' 2>/dev/null || return 1
}

# BLOCK_PORTS 为空 = 全协议；否则只拦指定 TCP 端口
ps_rule_spec() {
  if [ -n "$BLOCK_PORTS" ]; then
    echo "-p tcp -m multiport --dports $BLOCK_PORTS"
  else
    echo ""
  fi
}

# 快速检查规则是否在位
ps_rule_present() {
  uid=$1
  case "$uid" in ''|*[!0-9]*) return 1 ;; esac
  [ "$uid" -lt "$GUARD_UID_MIN" ] && return 1
  spec=$(ps_rule_spec)
  case "$PS_FW" in
    iptables) iptables -C OUTPUT -m owner --uid-owner "$uid" $spec -j REJECT >/dev/null 2>&1 ;;
    nft)
      if [ -n "$BLOCK_PORTS" ]; then
        nft list chain inet "$PS_NFT_TABLE" output 2>/dev/null | grep -q "skuid $uid .*dport"
      else
        nft list chain inet "$PS_NFT_TABLE" output 2>/dev/null | grep -q "skuid $uid reject"
      fi ;;
    *) return 1 ;;
  esac
}

# 按 UID 拦截出站：先放行局域网/P2P，再 REJECT
# 返回：0=新建 2=已存在 3=系统共享UID跳过 1=失败
ps_block_uid() {
  uid=$1
  case "$uid" in ''|*[!0-9]*) return 1 ;; esac
  [ "$uid" -lt "$GUARD_UID_MIN" ] && return 3

  added=0
  spec=$(ps_rule_spec)
  case "$PS_FW" in
    iptables)
      if [ "$LAN_ALLOW" = "1" ]; then
        for net in $LAN_NETS; do
          if ! iptables -C OUTPUT -m owner --uid-owner "$uid" -d "$net" -j ACCEPT 2>/dev/null; then
            iptables -I OUTPUT -m owner --uid-owner "$uid" -d "$net" -j ACCEPT 2>/dev/null
            added=1
          fi
        done
      fi
      if ! iptables -C OUTPUT -m owner --uid-owner "$uid" $spec -j REJECT 2>/dev/null; then
        iptables -A OUTPUT -m owner --uid-owner "$uid" $spec -j REJECT 2>/dev/null || return 1
        added=1
      fi
      if command -v ip6tables >/dev/null 2>&1; then
        if [ "$LAN_ALLOW" = "1" ]; then
          for net in $LAN_NETS6; do
            if ! ip6tables -C OUTPUT -m owner --uid-owner "$uid" -d "$net" -j ACCEPT 2>/dev/null; then
              ip6tables -I OUTPUT -m owner --uid-owner "$uid" -d "$net" -j ACCEPT 2>/dev/null
              added=1
            fi
          done
        fi
        if ! ip6tables -C OUTPUT -m owner --uid-owner "$uid" $spec -j REJECT 2>/dev/null; then
          ip6tables -A OUTPUT -m owner --uid-owner "$uid" $spec -j REJECT 2>/dev/null && added=1
        fi
      fi
      ;;
    nft)
      ps_nft_init || return 1
      if [ "$LAN_ALLOW" = "1" ]; then
        for net in $LAN_NETS; do
          if ! nft list chain inet "$PS_NFT_TABLE" output 2>/dev/null | grep -q "skuid $uid ip daddr $net accept"; then
            nft add rule inet "$PS_NFT_TABLE" output skuid "$uid" ip daddr "$net" accept 2>/dev/null
            added=1
          fi
        done
        for net in $LAN_NETS6; do
          if ! nft list chain inet "$PS_NFT_TABLE" output 2>/dev/null | grep -q "skuid $uid ip6 daddr $net accept"; then
            nft add rule inet "$PS_NFT_TABLE" output skuid "$uid" ip6 daddr "$net" accept 2>/dev/null
            added=1
          fi
        done
      fi
      if [ -n "$BLOCK_PORTS" ]; then
        for p in $(echo "$BLOCK_PORTS" | tr ',' ' '); do
          if ! nft list chain inet "$PS_NFT_TABLE" output 2>/dev/null | grep -q "skuid $uid tcp dport $p reject"; then
            nft add rule inet "$PS_NFT_TABLE" output skuid "$uid" tcp dport "$p" reject 2>/dev/null || return 1
            added=1
          fi
        done
      else
        if ! nft list chain inet "$PS_NFT_TABLE" output 2>/dev/null | grep -q "skuid $uid reject"; then
          nft add rule inet "$PS_NFT_TABLE" output skuid "$uid" reject 2>/dev/null || return 1
          added=1
        fi
      fi
      ;;
    *) return 1 ;;
  esac
  [ "$added" = "1" ] && return 0
  return 2
}

# 清掉某 UID 的全部规则
ps_clean_uid() {
  uid=$1
  case "$uid" in ''|*[!0-9]*) return 0 ;; esac
  i=0
  while [ $i -lt 60 ]; do
    spec=$(iptables -S OUTPUT 2>/dev/null | grep -m1 -- "--uid-owner $uid" | sed 's/^-A OUTPUT //')
    [ -z "$spec" ] && break
    iptables -D OUTPUT $spec 2>/dev/null || break
    i=$((i+1))
  done
  i=0
  while [ $i -lt 60 ]; do
    spec=$(ip6tables -S OUTPUT 2>/dev/null | grep -m1 -- "--uid-owner $uid" | sed 's/^-A OUTPUT //')
    [ -z "$spec" ] && break
    ip6tables -D OUTPUT $spec 2>/dev/null || break
    i=$((i+1))
  done
}

# appops / 定位 / 禁用 三组都要能"双向"：开了能生效，关了要能收回来。
# 只设不撤是热重载最大的坑 —— 面板上拨回去，实际限制还挂着，只能重启才恢复。
ps_appops_restrict() {
  for op in QUERY_ALL_PACKAGES GET_USAGE_STATS READ_PHONE_STATE; do
    cmd appops set "$1" "$op" ignore 2>/dev/null
  done
}

ps_appops_restore() {
  for op in QUERY_ALL_PACKAGES GET_USAGE_STATS READ_PHONE_STATE; do
    cmd appops set "$1" "$op" default 2>/dev/null
  done
}

ps_location_restrict() {
  cmd appops set "$1" FINE_LOCATION ignore 2>/dev/null
  cmd appops set "$1" COARSE_LOCATION ignore 2>/dev/null
}

ps_location_restore() {
  cmd appops set "$1" FINE_LOCATION default 2>/dev/null
  cmd appops set "$1" COARSE_LOCATION default 2>/dev/null
}

# 兼容旧调用：采集限制 + （按 RESTRICT_LOCATION）定位
ps_restrict_appops() {
  ps_appops_restrict "$1"
  [ "$RESTRICT_LOCATION" = "1" ] && ps_location_restrict "$1"
}

# 谁被我们禁过，要记住 —— 否则关掉激进模式时不敢乱 pm enable，
# 会把用户自己手动禁用的包一起打开。
PS_DIS_FILE() { echo "${STATS_DIR:-$MODDIR/stats}/disabled"; }
ps_disabled_mark() {
  f=$(PS_DIS_FILE); mkdir -p "${f%/*}" 2>/dev/null
  grep -qxF "$1" "$f" 2>/dev/null || echo "$1" >> "$f"
}
ps_disabled_has() { grep -qxF "$1" "$(PS_DIS_FILE)" 2>/dev/null; }
ps_disabled_unmark() {
  f=$(PS_DIS_FILE); [ -f "$f" ] || return 0
  grep -vxF "$1" "$f" > "$f.tmp" 2>/dev/null && mv "$f.tmp" "$f"
}

# 按当前配置把一个目标对齐到"应有的状态"（幂等，可反复调用）
ps_apply_one() {
  pkg=$1
  uid=$(ps_get_uid "$pkg")
  case "$uid" in ''|*[!0-9]*) return 4 ;; esac

  if [ "$RESTRICT_APPOPS" = "1" ]; then ps_appops_restrict "$pkg"; else ps_appops_restore "$pkg"; fi
  if [ "$RESTRICT_LOCATION" = "1" ]; then ps_location_restrict "$pkg"; else ps_location_restore "$pkg"; fi

  if [ "$HARD_DISABLE" = "1" ]; then
    pm disable-user --user 0 "$pkg" >/dev/null 2>&1 && ps_disabled_mark "$pkg"
  elif ps_disabled_has "$pkg"; then
    pm enable --user 0 "$pkg" >/dev/null 2>&1 && ps_disabled_unmark "$pkg"
  fi

  if [ "$PS_FW" != "none" ]; then
    ps_block_uid "$uid"
    rc=$?
    case "$rc" in
      0) ps_log "已拦截: $pkg (uid=$uid)" ;;
      1) ps_log "拦截失败: $pkg (uid=$uid)" ;;
      3) ps_log "跳过(共享系统UID): $pkg (uid=$uid)" ;;
    esac
    return $rc
  fi
  return 4
}

# 域名层：hosts 片段 + bind（检测到已被其他模块接管就跳过）
ps_hosts_apply() {
  HOSTS_SRC="$MODDIR/hosts.block"
  if [ "$DOMAIN_BLOCK" != "1" ]; then
    if mount 2>/dev/null | grep -q " $HOSTS_SRC "; then
      umount /system/etc/hosts 2>/dev/null
      ps_log "域名层已关闭"
    fi
    return 0
  fi
  if mount 2>/dev/null | grep -q " /system/etc/hosts "; then
    ps_log "域名层跳过：/system/etc/hosts 已被其他模块接管"
    return 2
  fi
  {
    echo "127.0.0.1 localhost"
    echo "::1 localhost"
    for d in $DOMAIN_LIST; do
      echo "0.0.0.0 $d"
      echo ":: $d"
    done
  } > "$HOSTS_SRC" 2>/dev/null
  mount --bind "$HOSTS_SRC" /system/etc/hosts 2>/dev/null || { ps_log "域名层挂载失败"; return 1; }
  ps_log "域名层已生效"
  return 0
}

# 域名层当前状态：off / on / blocked（hosts 被别的模块接管）/ pending
ps_domain_state() {
  _st="off"
  if [ "${DOMAIN_BLOCK:-0}" = "1" ]; then
    if mount 2>/dev/null | grep -q " $MODDIR/hosts.block "; then
      _st="on"
    elif mount 2>/dev/null | grep -q " /system/etc/hosts "; then
      _st="blocked"
    else
      _st="pending"
    fi
  fi
  echo "$_st"
}

ps_domain_json() {
  _st=$(ps_domain_state)
  _n=$(echo $DOMAIN_LIST | wc -w)
  printf '{"ok":true,"state":"%s","domains":%s}\n' "$_st" "$_n"
}
