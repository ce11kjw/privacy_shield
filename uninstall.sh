#!/system/bin/sh
# ===== 卸载恢复：防火墙规则与 hosts 重启自动清除，这里负责恢复 appops =====
# uninstall.sh 在开机早期执行，此时 cmd 服务未就绪，故后台等待开机完成后再重置

nohup sh -c '
  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ] && [ $i -lt 120 ]; do
    sleep 1
    i=$((i + 1))
  done
  sleep 5
  for pkg in \
    com.miui.guardprovider \
    com.mobiletools.systemhelper \
    com.qualcomm.qti.services.systemhelper
  do
    cmd appops reset "$pkg" 2>/dev/null
  done
' >/dev/null 2>&1 &
