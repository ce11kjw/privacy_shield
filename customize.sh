#!/system/bin/sh
# ===== 安装脚本 =====
#
# ⚠ 两个硬约束（都是踩出来的）：
#   1) 管理器执行本脚本时可能带 set -e。任何 `[ 条件 ] && 命令` 在条件不成立时返回 1，
#      会直接中断安装，管理器随后把模块标成「被禁用 / 待更新或待卸载」。
#      → 这里一律用 if，不用裸 && 做条件执行。
#   2) 缺文件不能让安装失败。升级包与旧包的文件清单可能不一致，
#      set_perm 打到不存在的路径上会返回非 0。
#      → 逐个判存在再授权。

# ---------- 免重启：KernelSU / APatch 官方热安装 ----------
# 写法照抄 bindhosts/bindhosts：无条件 export，不做 $KSU 分支。
#   · KernelSU / APatch：管理器替换完模块目录后直接执行 MODULE_HOT_RUN_SCRIPT，
#     按官方文档忽略 SIGPIPE —— 脚本里起的后台进程不会被安装器退出带走。
#   · Magisk：不认识这两个变量，直接忽略，走下面的兜底。
#   · 老版本 KernelSU（KSU_VER_CODE < 10670）会静默退回下次开机生效，不报错。
export MODULE_HOT_INSTALL_REQUEST="true"
export MODULE_HOT_RUN_SCRIPT="hotinstall.sh"

set_perm_recursive "$MODPATH" 0 0 0755 0644

for f in \
  service.sh uninstall.sh hotinstall.sh action.sh \
  common/config.sh common/api.sh common/firewall.sh common/domains.sh \
  common/dnsobs.sh common/dnsd.sh common/domapi.sh common/activate.sh \
  bin/xguard
do
  if [ -f "$MODPATH/$f" ]; then
    set_perm "$MODPATH/$f" 0 0 0755
  fi
done

VER=""
if [ -f "$MODPATH/module.prop" ]; then
  VER=$(grep '^version=' "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2)
fi

ui_print "================================"
ui_print " 隐私护盾 $VER"
ui_print " 按 UID 拦截预装组件公网出站"
ui_print " 放行局域网/P2P，互传不受影响"
ui_print " 刷入即生效，不需要重启"
ui_print "================================"

MODID=""
if [ -f "$MODPATH/module.prop" ]; then
  MODID=$(grep '^id=' "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2)
fi
if [ -z "$MODID" ]; then
  MODID=privacy_shield
fi
FINAL="/data/adb/modules/$MODID"

if [ "$KSU" = "true" ] || [ "$APATCH" = "true" ]; then
  ui_print "- 免重启：热安装，管理器替换完目录后立即激活"
  ui_print "  老版本 KernelSU（< 10670）不支持热安装，会自动退回下次开机；"
  ui_print "  刷完没生效就点模块卡片上的「执行」按钮，不必重启。"
else
  # Magisk 没有热安装接口：fork 一个脱离会话的进程，等最终目录就绪后再激活。
  # 这段在子 shell 里跑，不影响安装器的退出码。
  ui_print "- 免重启：安装完成后后台自动激活（约 5 秒）"
  ACT_WAIT='for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do if [ -f "$0/common/activate.sh" ]; then break; fi; sleep 1; done; if [ -f "$0/common/activate.sh" ]; then sh "$0/common/activate.sh"; fi'
  if command -v setsid >/dev/null 2>&1; then
    setsid sh -c "$ACT_WAIT" "$FINAL" >/dev/null 2>&1 &
  else
    nohup sh -c "$ACT_WAIT" "$FINAL" >/dev/null 2>&1 &
  fi
  ui_print "  若管理器把后台进程杀掉了：点模块卡片的「执行」，或面板「立即应用」"
fi

# 模块文件已经落位，运行时状态由激活流程负责；这里必须报告成功
exit 0
