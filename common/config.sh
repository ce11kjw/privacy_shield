#!/system/bin/sh
# ===== 隐私护盾 - 配置文件 =====
# 面板（设置页）改的是这份文件；改完会热重载，不需要重启手机

# 目标拦截包名（uid < 10000 的系统共享 UID 会被守卫自动跳过）
# 注：com.miui.cloudbackup（小米云备份）已从默认目标移除 —— 拦它会直接让云备份失败，
#     而备份上传的是用户自己的数据，不属于"采集上报"的范畴。旧版本残留的规则
#     会由 service.sh 的「退役目标清理」在启动时一并删掉。
TARGET_PACKAGES="
com.miui.guardprovider
com.mobiletools.systemhelper
com.qualcomm.qti.services.systemhelper
com.miui.analytics
com.miui.powerinsight
com.xiaomi.metoknlp
com.miui.securityadd
"

# 完整校验间隔（秒）：重新对齐 appops / 未安装判断 / 禁用逻辑
GUARD_INTERVAL=60

# 快速自愈间隔（秒）：只做 iptables -C 校验，缺规则立刻补回
FAST_CHECK_INTERVAL=5

# 采样间隔（秒）：有流量时用 ACTIVE，空闲时用 IDLE
ACTIVE_SAMPLE_INTERVAL=15
IDLE_SAMPLE_INTERVAL=120

# 规则缺失超过多少秒算异常（面板标红）
ALERT_AFTER=120

# 拦截范围：留空=全协议；填端口则只拦这些 TCP 端口（如 443,80）
BLOCK_PORTS=""

# 首次采样作为基线（1=规则建立前的历史计数不计入累计，0=全部计入）
COUNT_FROM_ZERO=1

# 放行局域网/P2P（1=放行 0=全拦）
LAN_ALLOW=1

# appops 采集限制 / 定位限制
RESTRICT_APPOPS=1
RESTRICT_LOCATION=1

# 激进模式：直接禁用整个包（默认关）
HARD_DISABLE=0

# 域名层（hosts）。1=启用，会把 DOMAIN_LIST 写进 hosts 并 bind 到 /system/etc/hosts
# 注意：若已有其他模块（如 XGuard）接管 hosts，会自动跳过并在日志里说明
DOMAIN_BLOCK="0"
DOMAIN_LIST="
tracking.miui.com
mcc.inf.miui.com
mcc.intl.inf.miui.com
mqs-api.pt.miui.com
data.pt.xiaomi.com
power.pt.xiaomi.com
kumiho.pt.xiaomi.com
"
