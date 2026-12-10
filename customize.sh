#!/system/bin/sh
# ===== 安装脚本 =====

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/hotinstall.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/common/activate.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
set_perm "$MODPATH/common/firewall.sh" 0 0 0755
set_perm "$MODPATH/common/config.sh" 0 0 0755
set_perm "$MODPATH/common/api.sh" 0 0 0755
set_perm "$MODPATH/common/domains.sh" 0 0 0755
set_perm "$MODPATH/common/dnsobs.sh" 0 0 0755
set_perm "$MODPATH/common/dnsd.sh" 0 0 0755
set_perm "$MODPATH/common/domapi.sh" 0 0 0755
set_perm "$MODPATH/bin/xguard" 0 0 0755

VER=$(grep '^version=' "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2)

ui_print "================================"
ui_print " 隐私护盾 $VER"
ui_print " 按 UID 拦截预装组件公网出站"
ui_print " 放行局域网/P2P，互传不受影响"
ui_print " 刷入后重启生效，卸载即恢复"
ui_print "================================"

# ---------- 首次刷入免重启 ----------
# 本模块不使用 system/ 覆盖层，规则全是运行时状态，因此安装完就能生效。
# 但 customize.sh 结束时 $MODPATH 会被 Magisk 移到 /data/adb/modules/<id>，
# 所以要等最终目录就绪；setsid 让它脱离安装器的会话，管理器退出不会带走它。
MODID=$(grep '^id=' "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2)
[ -z "$MODID" ] && MODID=privacy_shield
FINAL="/data/adb/modules/$MODID"

# KernelSU / APatch：走官方热安装接口（MODULE_HOT_INSTALL_REQUEST）。
# 管理器会在替换完模块目录之后直接执行 MODULE_HOT_RUN_SCRIPT，
# 且按官方说明忽略 SIGPIPE —— 脚本里起的后台进程不会被安装器退出带走。
#
# Magisk 没有这个接口：只能自己 fork 一个脱离会话的进程，等最终目录就绪后激活。
if [ "$KSU" = "true" ] || [ "$APATCH" = "true" ]; then
  export MODULE_HOT_INSTALL_REQUEST=true
  export MODULE_HOT_RUN_SCRIPT=hotinstall.sh
  ui_print "- 免重启：热安装，管理器替换完目录后立即激活"
else
  ui_print "- 免重启：安装完成后后台自动激活（约 5 秒）"
  ACT_WAIT='for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do [ -f "$0/common/activate.sh" ] && break; sleep 1; done; [ -f "$0/common/activate.sh" ] && sh "$0/common/activate.sh"'
  if command -v setsid >/dev/null 2>&1; then
    setsid sh -c "$ACT_WAIT" "$FINAL" >/dev/null 2>&1 &
  else
    nohup sh -c "$ACT_WAIT" "$FINAL" >/dev/null 2>&1 &
  fi
  ui_print "  若管理器会杀掉后台进程，刷完后点模块卡片上的「执行」按钮一次即可"
fi

exit 0
