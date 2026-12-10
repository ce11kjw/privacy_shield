#!/system/bin/sh
# ===== KernelSU / APatch 热安装回调 =====
#
# customizable 里设置 MODULE_HOT_RUN_SCRIPT=hotinstall.sh，
# 管理器在**替换完模块目录之后**直接执行本脚本（不需要重启），
# 且按官方说明忽略 SIGPIPE —— 这里起的后台进程不会被安装器的退出带走。
#
# 它只负责转交给 common/activate.sh：停旧守护 → 对齐规则 → 起新守护。

MODDIR=${0%/*}
exec sh "$MODDIR/common/activate.sh"
