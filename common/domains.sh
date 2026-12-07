#!/system/bin/sh
# ===== 域名防护引擎：多源订阅 + 自定义黑/白名单 + hosts 生成与挂载 =====
# 与 UID 防火墙独立：UID 层管"谁能出去"，域名层管"哪些域名解析不到"

DG_DIR="$MODDIR/domains"
SRC_DIR="$DG_DIR/src"
SRC_CONF="$DG_DIR/sources.conf"
BLOCK_LIST="$DG_DIR/block.list"
ALLOW_LIST="$DG_DIR/allow.list"
HOSTS_OUT="$MODDIR/hosts.block"
DG_STATS="$DG_DIR/stats.json"
DG_CONF="$DG_DIR/engine.conf"

MAX_RULES_DEFAULT=200000

dg_log() { /system/bin/log -t PrivacyShield "[域名] $1" 2>/dev/null; }

dg_init() {
  mkdir -p "$SRC_DIR" 2>/dev/null
  [ -f "$DG_CONF" ] || printf 'enabled=1\nobserve=1\nmax_rules=%s\n' "$MAX_RULES_DEFAULT" > "$DG_CONF"
  [ -f "$BLOCK_LIST" ] || : > "$BLOCK_LIST"
  [ -f "$ALLOW_LIST" ] || : > "$ALLOW_LIST"
  if [ ! -f "$SRC_CONF" ]; then
    cat > "$SRC_CONF" <<'EOF'
adaway|AdAway|https://adaway.org/hosts.txt|1
antiad|anti-AD|https://anti-ad.net/easylist.txt|1
goodbyeads|GoodbyeAds|https://raw.githubusercontent.com/jerryn70/GoodbyeAds/master/GoodbyeAds.txt|1
hagezi_light|HaGeZi Light|https://raw.githubusercontent.com/hagezi/dns-blocklists/main/hosts/light.txt|1
stevenblack|StevenBlack|https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts|0
EOF
  fi
}

dg_conf_get() {
  key=$1; def=$2
  v=$(grep -m1 "^$key=" "$DG_CONF" 2>/dev/null | cut -d= -f2-)
  [ -z "$v" ] && v="$def"
  echo "$v"
}

dg_conf_set() {
  key=$1; val=$2
  if grep -q "^$key=" "$DG_CONF" 2>/dev/null; then
    sed -i "s|^$key=.*|$key=$val|" "$DG_CONF"
  else
    echo "$key=$val" >> "$DG_CONF"
  fi
}

# 从各种格式里抽域名：hosts / easylist(||a.com^) / 纯域名
dg_extract() {
  awk '
    function trim(s){ gsub(/^[ \t\r]+|[ \t\r]+$/,"",s); return s }
    {
      line=$0
      sub(/\r$/,"",line)
      if (line ~ /^[ \t]*#/ || line ~ /^[ \t]*$/) next
      # easylist: ||domain^
      if (line ~ /^\|\|/) {
        d=line; sub(/^\|\|/,"",d); sub(/\^.*$/,"",d); sub(/[\/|].*$/,"",d)
      } else if (line ~ /^0\.0\.0\.0/ || line ~ /^127\.0\.0\.1/ || line ~ /^::/) {
        # hosts 格式
        if (line ~ /^0\.0\.0\.0/) { d=line; sub(/^0\.0\.0\.0[ \t]+/,"",d) }
        else if (line ~ /^127\.0\.0\.1/) { d=line; sub(/^127\.0\.0\.1[ \t]+/,"",d) }
        else { d=line; sub(/^::[ \t]*/,"",d) }
        sub(/[ \t].*$/,"",d)
      } else {
        d=line
        sub(/[ \t].*$/,"",d)
      }
      d=trim(d)
      if (d=="localhost" || d=="localhost.localdomain" || d ~ /\.in-addr\.arpa$/ || d ~ /\.ip6\.arpa$/) next
      if (d !~ /^[A-Za-z0-9_.-]+$/) next
      if (d !~ /\./) next
      print tolower(d)
    }
  ' | sort -u
}

dg_download() {
  id=$1; url=$2
  out="$SRC_DIR/$id.list"
  ok=0
  if command -v curl >/dev/null 2>&1; then
    curl -sSL --max-time 90 --retry 1 -o "$out.tmp" "$url" 2>/dev/null && ok=1
  fi
  if [ "$ok" != "1" ]; then
    p=$(command -v busybox >/dev/null 2>&1 && echo busybox || echo "/data/adb/ksu/bin/busybox")
    $p wget -q -O "$out.tmp" "$url" 2>/dev/null && ok=1
  fi
  if [ "$ok" != "1" ] || [ ! -s "$out.tmp" ]; then
    rm -f "$out.tmp"
    dg_log "下载失败: $id"
    return 1
  fi
  dg_extract < "$out.tmp" > "$out"
  rm -f "$out.tmp"
  dg_log "已更新源 $id：$(wc -l < "$out") 条"
  return 0
}

dg_update() {
  which=$1
  dg_init
  n_ok=0; n_fail=0
  while IFS='|' read -r id name url en; do
    [ -z "$id" ] && continue
    [ "$en" != "1" ] && continue
    [ -n "$which" ] && [ "$which" != "all" ] && [ "$which" != "$id" ] && continue
    if dg_download "$id" "$url"; then n_ok=$((n_ok+1)); else n_fail=$((n_fail+1)); fi
  done < "$SRC_CONF"
  dg_build
  dg_log "更新完成：成功 $n_ok 失败 $n_fail"
}

# 生成 hosts 并挂载
dg_build() {
  dg_init
  enabled=$(dg_conf_get enabled 1)
  maxr=$(dg_conf_get max_rules "$MAX_RULES_DEFAULT")

  tmp="$DG_DIR/all.tmp"
  : > "$tmp"
  while IFS='|' read -r id name url en; do
    [ "$en" = "1" ] || continue
    [ -f "$SRC_DIR/$id.list" ] && cat "$SRC_DIR/$id.list" >> "$tmp"
  done < "$SRC_CONF"
  [ -s "$BLOCK_LIST" ] && dg_extract < "$BLOCK_LIST" >> "$tmp"
  sort -u "$tmp" > "$tmp.u" 2>/dev/null
  # 白名单剔除
  if [ -s "$ALLOW_LIST" ]; then
    dg_extract < "$ALLOW_LIST" > "$DG_DIR/allow.tmp"
    grep -vxF -f "$DG_DIR/allow.tmp" "$tmp.u" > "$tmp.f" 2>/dev/null
    mv "$tmp.f" "$tmp.u"
  fi
  total=$(wc -l < "$tmp.u" 2>/dev/null); case "$total" in ''|*[!0-9]*) total=0 ;; esac
  if [ "$total" -gt "$maxr" ]; then head -n "$maxr" "$tmp.u" > "$tmp.c"; mv "$tmp.c" "$tmp.u"; total=$maxr; fi

  {
    echo "# PrivacyShield $(date +%s) rules=$total"
    echo "127.0.0.1 localhost"
    echo "::1 localhost"
    while read -r d; do
      [ -n "$d" ] && echo "0.0.0.0 $d"
    done < "$tmp.u"
  } > "$HOSTS_OUT.tmp"

  cat "$HOSTS_OUT.tmp" > "$HOSTS_OUT"    # 原地写，保持 inode，bind 挂载才会生效
  rm -f "$HOSTS_OUT.tmp"
  rm -f "$tmp" "$tmp.u" "$DG_DIR/allow.tmp"
  RULES_NOW=$total
  dg_log "hosts 生成：$total 条"

  dg_mount
  dg_write_stats
}

dg_mount() {
  enabled=$(dg_conf_get enabled 1)
  if [ "$enabled" != "1" ]; then
    grep -q "^# PrivacyShield" /system/etc/hosts 2>/dev/null && umount /system/etc/hosts 2>/dev/null
    return 0
  fi
  [ -f "$HOSTS_OUT" ] || return 1
  our_inode=$(stat -c %i "$HOSTS_OUT" 2>/dev/null)
  cur_inode=$(stat -c %i /system/etc/hosts 2>/dev/null)
  # 已经是我们的文件（inode 一致）就直接返回
  if [ -n "$our_inode" ] && [ "$our_inode" = "$cur_inode" ]; then
    return 0
  fi
  # 旧的自家挂载（inode 变了）先卸载重建
  if grep -q "^# PrivacyShield" /system/etc/hosts 2>/dev/null; then
    umount /system/etc/hosts 2>/dev/null
    sleep 1
  fi
  # 仍被占用 = 其它模块接管，让位
  if mount 2>/dev/null | grep -q " /system/etc/hosts "; then
    dg_log "hosts 已被其它模块接管，域名层不挂载"
    return 2
  fi
  mount --bind "$HOSTS_OUT" /system/etc/hosts 2>/dev/null || { dg_log "挂载失败"; return 1; }
  dg_log "域名层已挂载（$(wc -l < "$HOSTS_OUT") 行）"
  return 0
}

dg_write_stats() {
  now=$(date +%s 2>/dev/null)
  st=""
  s=""
  while IFS='|' read -r id name url en; do
    [ -z "$id" ] && continue
    c=0; [ -f "$SRC_DIR/$id.list" ] && c=$(wc -l < "$SRC_DIR/$id.list" 2>/dev/null)
    case "$c" in ''|*[!0-9]*) c=0 ;; esac
    mt=0; [ -f "$SRC_DIR/$id.list" ] && mt=$(stat -c %Y "$SRC_DIR/$id.list" 2>/dev/null)
    st="$st$s{\"id\":\"$id\",\"name\":\"$name\",\"enabled\":$en,\"count\":$c,\"updated\":${mt:-0}}"
    s=","
  done < "$SRC_CONF"
  br=0; [ -f "$BLOCK_LIST" ] && br=$(grep -cvE '^[[:space:]]*(#|$)' "$BLOCK_LIST" 2>/dev/null)
  ar=0; [ -f "$ALLOW_LIST" ] && ar=$(grep -cvE '^[[:space:]]*(#|$)' "$ALLOW_LIST" 2>/dev/null)
  case "$br" in ''|*[!0-9]*) br=0 ;; esac
  case "$ar" in ''|*[!0-9]*) ar=0 ;; esac
  hr=0; [ -f "$HOSTS_OUT" ] && hr=$(wc -l < "$HOSTS_OUT" 2>/dev/null)
  case "$hr" in ''|*[!0-9]*) hr=0 ;; esac
  mounted=0; grep -q "^# PrivacyShield" /system/etc/hosts 2>/dev/null && mounted=1
  occupied=0; [ "$mounted" = "0" ] && mount 2>/dev/null | grep -q " /system/etc/hosts " && occupied=1
  printf '{"built_at":%s,"enabled":%s,"mounted":%s,"hosts_occupied":%s,"rules":%s,"hosts_lines":%s,"block_custom":%s,"allow_custom":%s,"sources":[%s]}\n' \
    "${now:-0}" "$(dg_conf_get enabled 1)" "$mounted" "$occupied" "$RULES_NOW" "$hr" "$br" "$ar" "$st" > "$DG_STATS"
}

dg_status() { [ -f "$DG_STATS" ] && cat "$DG_STATS" || echo '{"built_at":0,"enabled":1,"mounted":0,"hosts_occupied":0,"rules":0,"hosts_lines":0,"block_custom":0,"allow_custom":0,"sources":[]}'; }

dg_add_block() {
  d=$(echo "$1" | tr 'A-Z' 'a-z')
  [ -z "$d" ] && return 1
  grep -qxF "$d" "$BLOCK_LIST" 2>/dev/null && { dg_log "$d 已在黑名单"; return 0; }
  echo "$d" >> "$BLOCK_LIST"
  grep -vxF "$d" "$ALLOW_LIST" > "$ALLOW_LIST.tmp" 2>/dev/null && mv "$ALLOW_LIST.tmp" "$ALLOW_LIST"
  dg_build
  dg_log "已封禁 $d"
}

dg_add_allow() {
  d=$(echo "$1" | tr 'A-Z' 'a-z')
  [ -z "$d" ] && return 1
  grep -qxF "$d" "$ALLOW_LIST" 2>/dev/null || echo "$d" >> "$ALLOW_LIST"
  grep -vxF "$d" "$BLOCK_LIST" > "$BLOCK_LIST.tmp" 2>/dev/null && mv "$BLOCK_LIST.tmp" "$BLOCK_LIST"
  dg_build
  dg_log "已放行 $d"
}

dg_remove_rule() {
  d=$(echo "$1" | tr 'A-Z' 'a-z')
  grep -vxF "$d" "$BLOCK_LIST" > "$BLOCK_LIST.tmp" 2>/dev/null; mv "$BLOCK_LIST.tmp" "$BLOCK_LIST" 2>/dev/null
  grep -vxF "$d" "$ALLOW_LIST" > "$ALLOW_LIST.tmp" 2>/dev/null; mv "$ALLOW_LIST.tmp" "$ALLOW_LIST" 2>/dev/null
  dg_build
}

# 查询某域名当前状态：blocked / allowed / unknown
dg_check() {
  d=$(echo "$1" | tr 'A-Z' 'a-z')
  [ -z "$d" ] && { echo unknown; return; }
  if [ -f "$ALLOW_LIST" ] && grep -qxF "$d" "$ALLOW_LIST" 2>/dev/null; then echo allowed; return; fi
  if [ -f "$HOSTS_OUT" ] && grep -qF " $d" "$HOSTS_OUT" 2>/dev/null; then echo blocked; return; fi
  echo unknown
}
