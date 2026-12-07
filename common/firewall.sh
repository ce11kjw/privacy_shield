#!/system/bin/sh
# ===== 防火墙函数库（iptables / ip6tables / nftables 自适应）=====

PS_NFT_TABLE="ps_filter"

# 本地/局域网/P2P 放行网段（小米互传、屏幕流转、Wi-Fi Direct 走这些地址）
# 可自行增删：LAN_ALLOW=1 时启用
LAN_NETS="10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 224.0.0.0/4"
LAN_NETS6="fe80::/10 ff00::/8"

# 多方法获取包的 UID
ps_get_uid() {
  pkg=$1
  uid=""
  line=$(dumpsys package "$pkg" 2>/dev/null | grep -m1 "userId=")
  if [ -n "$line" ]; then
    uid=$(echo "$line" | sed 's/.*userId=\([0-9]*\).*/\1/')
  fi
  if [ -z "$uid" ]; then
    p=$(pm list packages -U "$pkg" 2>/dev/null | head -1)
    [ -n "$p" ] && uid=$(echo "$p" | sed 's/.*uid://')
  fi
  if [ -z "$uid" ] && [ -d "/data/data/$pkg" ]; then
    uid=$(stat -c %u "/data/data/$pkg" 2>/dev/null)
  fi
  echo "$uid"
}

# 检测可用防火墙后端：优先 iptables（小米内核兼容性最好），不可用则 nft
ps_fw_detect() {
  if command -v iptables >/dev/null 2>&1 && iptables -L OUTPUT -n >/dev/null 2>&1; then
    PS_FW="iptables"
  elif command -v nft >/dev/null 2>&1; then
    PS_FW="nft"
  else
    PS_FW="none"
  fi
}

# nft 独立表初始化（不碰系统自带表，避免冲突）
ps_nft_init() {
  nft list table inet "$PS_NFT_TABLE" >/dev/null 2>&1 && return 0
  nft add table inet "$PS_NFT_TABLE" 2>/dev/null || return 1
  nft add chain inet "$PS_NFT_TABLE" output '{ type filter hook output priority 0; policy accept; }' 2>/dev/null || return 1
}

# 按 UID 拦截出站：先放行局域网/P2P（互传等本地传输），再 REJECT 公网
# 返回值：0=新建规则成功  2=规则已存在(未新建)  3=共享系统UID已跳过  1=失败
ps_block_uid() {
  uid=$1
  # --- 共享系统 UID 守卫（v1.4.1）---
  # uid < 10000 属于系统共享 UID（1000 system / 1001 radio / 1002 bluetooth /
  # 1010 wifi / 1027 nfc / 2000 shell ...），按 UID 拦截会连带切断
  # system_server、time_daemon(NTP) 等整组进程的公网，绝不能拦。
  case "$uid" in ''|*[!0-9]*) return 1 ;; esac
  [ "$uid" -lt 10000 ] && return 3
  added=0
  [ -z "$uid" ] && return 1
  case "$PS_FW" in
    iptables)
      # 放行局域网/P2P 网段（规则插在最前，优先匹配）
      if [ "$LAN_ALLOW" = "1" ]; then
        for net in $LAN_NETS; do
          if ! iptables -C OUTPUT -m owner --uid-owner "$uid" -d "$net" -j ACCEPT 2>/dev/null; then
            iptables -I OUTPUT -m owner --uid-owner "$uid" -d "$net" -j ACCEPT 2>/dev/null
            added=1
          fi
        done
      fi
      # 其余出站 REJECT
      if ! iptables -C OUTPUT -m owner --uid-owner "$uid" -j REJECT 2>/dev/null; then
        iptables -A OUTPUT -m owner --uid-owner "$uid" -j REJECT 2>/dev/null || return 1
        added=1
      fi
      # IPv6 同理：放行链路本地/组播，其余 REJECT
      if command -v ip6tables >/dev/null 2>&1; then
        if [ "$LAN_ALLOW" = "1" ]; then
          for net in $LAN_NETS6; do
            if ! ip6tables -C OUTPUT -m owner --uid-owner "$uid" -d "$net" -j ACCEPT 2>/dev/null; then
              ip6tables -I OUTPUT -m owner --uid-owner "$uid" -d "$net" -j ACCEPT 2>/dev/null
              added=1
            fi
          done
        fi
        if ! ip6tables -C OUTPUT -m owner --uid-owner "$uid" -j REJECT 2>/dev/null; then
          ip6tables -A OUTPUT -m owner --uid-owner "$uid" -j REJECT 2>/dev/null && added=1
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
      if ! nft list chain inet "$PS_NFT_TABLE" output 2>/dev/null | grep -q "skuid $uid reject"; then
        nft add rule inet "$PS_NFT_TABLE" output skuid "$uid" reject 2>/dev/null || return 1
        added=1
      fi
      ;;
    *) return 1 ;;
  esac
  [ "$added" = "1" ] && return 0
  return 2
}

# appops 限制采集权限（去掉 INTERNET：它按 UID 生效，易误伤同 UID 应用如小米互传）
ps_restrict_appops() {
  pkg=$1
  for op in QUERY_ALL_PACKAGES GET_USAGE_STATS READ_PHONE_STATE; do
    cmd appops set "$pkg" "$op" ignore 2>/dev/null
  done
  if [ "$RESTRICT_LOCATION" = "1" ]; then
    cmd appops set "$pkg" FINE_LOCATION ignore 2>/dev/null
    cmd appops set "$pkg" COARSE_LOCATION ignore 2>/dev/null
  fi
}
