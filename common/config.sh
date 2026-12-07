#!/system/bin/sh
# ===== 隐私护盾 - 配置文件（可自行编辑后重新刷入/重启生效）=====

# 目标拦截包名（图片中确认的三个组件，可自行增删）
# 1) com.miui.guardprovider          系统安全组件（反诈/云端检测/录屏上传）
# 2) com.mobiletools.systemhelper     联通定制 SystemHelper（向 dm.wo.com.cn 上报）
# 3) com.qualcomm.qti.services.systemhelper  高通 System Helper Service
TARGET_PACKAGES="
com.miui.guardprovider
com.mobiletools.systemhelper
com.qualcomm.qti.services.systemhelper
com.miui.analytics
com.miui.powerinsight
com.xiaomi.metoknlp
com.miui.securityadd
com.miui.cloudbackup
"

# 守护循环间隔（秒）：周期性检查并补回防火墙规则，防止网络切换后规则丢失
GUARD_INTERVAL=60

# 放行局域网/P2P 网段（1=放行 0=全拦）
# 默认开启：保证小米互传、屏幕流转、Wi-Fi Direct 等本地传输不受影响，
# 只拦截目标组件访问公网（上传数据仍被切断）
LAN_ALLOW=1

# 是否限制 appops 采集权限（1=限制 0=不限制）
RESTRICT_APPOPS=1

# 是否限制目标组件定位（1=限制 0=不限制）
RESTRICT_LOCATION=1

# 激进模式：直接 pm disable-user 禁用整个包（1=启用 0=关闭，默认关闭）
# 警告：禁用 guardprovider 可能导致“设置-安全”页面异常，谨慎开启
HARD_DISABLE=0
