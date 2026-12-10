#!/system/bin/sh
# ===== 卸载恢复 =====
# 开机早期 cmd 服务未就绪，这里后台等到开机完成再处理：
#   1) 解绑域名层 hosts
#   2) 清掉本模块建立的 iptables 规则（按实际存在的规则逐条删）
#   3) 重置 appops
#   4) 把激进模式禁用的包恢复启用（否则卸载后这些组件一直是停用状态）

nohup sh -c '
  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ] && [ $i -lt 120 ]; do
    sleep 1
    i=$((i + 1))
  done
  sleep 5

  if mount 2>/dev/null | grep -q "privacy_shield/hosts.block"; then
    umount /system/etc/hosts 2>/dev/null
  fi

  # 含 com.miui.cloudbackup：v1 曾把它当目标，这里留着是为了把老机器上的残留规则清干净
  for pkg in \
    com.miui.guardprovider \
    com.mobiletools.systemhelper \
    com.miui.analytics \
    com.miui.powerinsight \
    com.xiaomi.metoknlp \
    com.miui.securityadd \
    com.miui.cloudbackup
  do
    u=$(dumpsys package "$pkg" 2>/dev/null | grep -m1 "userId=" | sed "s/.*userId=\([0-9]*\).*/\1/")
    case "$u" in ""|*[!0-9]*) ;; *)
      while :; do
        s=$(iptables -S OUTPUT 2>/dev/null | grep -m1 -- "--uid-owner $u" | sed "s/^-A OUTPUT //")
        [ -z "$s" ] && break
        iptables -D OUTPUT $s 2>/dev/null || break
      done
      while :; do
        s=$(ip6tables -S OUTPUT 2>/dev/null | grep -m1 -- "--uid-owner $u" | sed "s/^-A OUTPUT //")
        [ -z "$s" ] && break
        ip6tables -D OUTPUT $s 2>/dev/null || break
      done
      ;;
    esac
    cmd appops reset "$pkg" 2>/dev/null
    # 没被禁用的包这条是 no-op；被禁用的包必须恢复，不然用户会觉得"卸载了怎么还没好"
    pm enable --user 0 "$pkg" >/dev/null 2>&1
  done
' >/dev/null 2>&1 &
