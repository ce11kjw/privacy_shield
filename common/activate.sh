#!/system/bin/sh
# ===== 首次刷入免重启 · 激活入口 =====
#
# 为什么这个模块可以不重启就生效：
#   它不使用 system/ 覆盖层（不往 overlay 里塞文件），全部手段都是运行时状态 ——
#   iptables / ip6tables 规则、appops、pm disable、hosts 的 bind mount、一个守护进程。
#   这些都不依赖开机挂载，安装完就能直接建立。
#
# 三个调用方：
#   1. hotinstall.sh —— KernelSU / APatch 的官方热安装回调（MODULE_HOT_RUN_SCRIPT）
#   2. action.sh     —— 管理器模块卡片上的「执行」按钮
#   3. Magisk 侧由 customize.sh fork 的脱离会话进程调用（Magisk 没有热安装接口）
#
# 幂等：跑几次结果都一样，不会重复加规则；但会重启守护进程（见下）。

MODDIR=${0%/*}
MODDIR=${MODDIR%/common}

[ -f "$MODDIR/module.prop" ] || { echo "模块目录不完整：$MODDIR"; exit 1; }

if [ -f "$MODDIR/disable" ]; then
  echo "模块已被禁用，跳过激活"
  exit 0
fi

# ---------- 1) 先停旧实例 ----------
# 热安装时旧版本的 service.sh 还在跑，它守着的是旧规则、旧路径；
# 不停掉会出现两个守护进程抢同一份 pidfile 与统计文件。
OLD=$(ps -A -o PID,ARGS 2>/dev/null | grep 'privacy_shield/servic[e].sh' | awk '{print $1}' | head -1)
if [ -n "$OLD" ]; then
  kill "$OLD" 2>/dev/null
  sleep 1
  kill -9 "$OLD" 2>/dev/null
  echo "已停止旧守护进程 $OLD"
fi
rm -f "$MODDIR/service.pid" 2>/dev/null

# ---------- 2) 规则 / appops / 定位 / 禁用 / hosts 全部对齐 ----------
sh "$MODDIR/common/api.sh" apply

# ---------- 3) 起新守护进程 ----------
# PS_NO_WAIT=1 跳过 wait_boot 的 8 秒 —— 装完之后系统早就起来了
if command -v setsid >/dev/null 2>&1; then
  PS_NO_WAIT=1 setsid sh "$MODDIR/service.sh" >/dev/null 2>&1 &
else
  PS_NO_WAIT=1 nohup sh "$MODDIR/service.sh" >/dev/null 2>&1 &
fi
sleep 2

if ps -A -o PID,ARGS 2>/dev/null | grep -q 'privacy_shield/servic[e].sh'; then
  echo "守护进程已启动"
else
  echo "守护进程启动失败（规则已生效，自愈暂不可用）"
fi

/system/bin/log -t PrivacyShield "激活完成（免重启）" 2>/dev/null
exit 0
