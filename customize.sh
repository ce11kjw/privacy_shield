#!/system/bin/sh
# ===== 安装脚本 =====

# 确保脚本具备执行权限
set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
set_perm "$MODPATH/common/firewall.sh" 0 0 0755
set_perm "$MODPATH/common/config.sh" 0 0 0755

ui_print "================================"
ui_print " 隐私护盾 v1.3 by 明月清心"
ui_print " 拦截预装组件上传（应用列表/录屏/设备信息）"
ui_print " 刷入后重启生效，卸载即恢复"
ui_print "================================"

exit 0
