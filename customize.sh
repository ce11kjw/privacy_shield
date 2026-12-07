#!/system/bin/sh
# ===== 安装脚本 =====

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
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

exit 0
