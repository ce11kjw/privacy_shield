# 隐私护盾 · 组件上传拦截

预装采集组件的出站防火墙 + 自建域名防护引擎（Magisk / KernelSU / APatch）。

## 两个引擎，一套面板

### 1. UID 防火墙
- 按 UID 拦截公网出站（iptables / ip6tables），放行局域网与 P2P —— 小米互传、投屏、Wi-Fi Direct 不受影响
- **共享系统 UID 守卫**：`uid < 10000`（system / radio / bluetooth / wifi / nfc / shell）一律跳过
- **5 秒快速自愈**：规则被网络切换 / 系统重置清掉后立即补回
- **自适应采样**：有流量 15s、空闲 120s，落盘累计包数与字节
- appops 采集限制：QUERY_ALL_PACKAGES / GET_USAGE_STATS / READ_PHONE_STATE / 定位

### 2. 域名防护（自建，不依赖 XGuard）
- 多源订阅：AdAway、anti-AD、1Hosts Lite、StevenBlack、HaGeZi（可开关）
- 自定义封禁 / 放行（放行优先于订阅）
- 生成 hosts 并 bind 到 `/system/etc/hosts`
- **不抢宿主**：检测到 hosts 已被其它模块接管时自动让位，面板给出提示

### 3. 实时域名
- 用系统自带 `tcpdump` 抓 DNS 查询（仅记录 A/AAAA/HTTPS 记录名，不抓正文）
- 落库 `domains/dns.csv`，面板显示最近访问域名、是否命中规则、一键封禁

## 面板（Miuix 风格 · 六页）

底部浮动 dock 六页，深浅色跟随系统，也可手动切换 + 换强调色（存 localStorage）：

| 页 | 内容 |
|---|---|
| 首页 | 守护状态与运行时长、近 10 分钟 / 1 小时 / 累计 KPI、生效目标进度、趋势（24h / 7d / 30d × 包数 / 流量）、最近拦截 |
| 拦截 | 目标列表（状态徽章 / 累计包数 / 最后尝试 / 24h 活跃分钟）、搜索、移除、添加；规则缺失横幅告警 |
| 域名 | 引擎与观察双开关、规则条数与源数、规则源开关、自定义封禁 / 放行 / 解除、实时域名一键封禁 |
| 设置 | 局域网放行、拦截范围（全协议 / 443,80 / 443）、激进模式、采集与定位限制、四档间隔、**立即应用（热重载）**、导出 CSV、重载服务、恢复默认 |
| 主题 | 跟随系统 / 浅色 / 深色、六种强调色 |
| 关于 | 版本与构建次数、防火墙后端、统计目录、查看规则 / 日志、重看欢迎页、免责 |

首次打开有一次欢迎页（三条说明），之后可通过「关于 → 重看欢迎页」再看。

### 面板性能

面板每次刷新只发**一条** shell 命令（`api.sh dump`，一次返回状态/趋势/事件/域名），
而不是原来四条；状态采集里把 `iptables -L -v` 全表换成了 `iptables -S` 只取 UID，
守护进程存活判断改读 pidfile，开关类配置写入不再重启守护进程。

前端这边：开关是乐观更新（先拨过去再发请求，失败回滚），
轮询 20 秒且只在「首页 / 拦截」两页跑，切页时按数据新鲜度补刷。

## 热重载（改完不用重启手机）

面板上所有开关都是「写配置 → 对齐运行时」，不需要重启手机：

| 改动 | 生效方式 |
|---|---|
| 功能开关 / 间隔 / 拦截范围 | `set` 写盘后重启守护进程，约 2 秒 |
| 域名层开关 / 规则源 / 黑白名单 | 即时 `dg_build` + `dg_mount`；关闭时立即 `umount` |
| 激进模式 / 采集限制 / 定位限制 | **双向**：开启时设置，关闭时把 appops 还原成 `default`；被禁用的包只恢复「我们禁过的」 |
| 目标增删 | 即时重建规则；退役目标连带清掉规则、恢复启用状态 |

设置页另有「立即应用（热重载）」，一次性把规则 / appops / 禁用 / hosts 全部对齐，不重启守护进程。

首次刷入、升级覆盖都不需要重启（见上面的安装章节）。
只有一种情况要用手动入口：**管理器把安装器起的后台进程杀掉了** ——
这时点模块卡片上的「执行」，或面板里的「立即应用（热重载）」，效果一样。

## 默认拦截目标

| 包 | 上传内容 |
|---|---|
| com.miui.guardprovider | 安全组件：反诈/云端检测上报 |
| com.mobiletools.systemhelper | 联通定制服务上报（dm.wo.com.cn） |
| com.miui.analytics | OneTrack：IMEI/OAID/机型 + 应用安装卸载清单 + WiFi/基站 |
| com.miui.powerinsight | 耗电洞察：使用时长/耗电/唤醒 + 系统日志 |
| com.xiaomi.metoknlp | 网络定位：周边 WiFi/基站 → 高德/百度/腾讯 |
| com.miui.securityadd | 安全中心插件上报 |

> `com.qualcomm.qti.services.systemhelper` 在配置里，但 UID=1000，被守卫跳过。
>
> `com.miui.cloudbackup`（小米云备份）**已从默认目标移除**：备份上传的是用户自己的数据，不属于采集上报，
> 拦它只会让云备份直接失败。旧版本残留的 iptables 规则由 `service.sh` 启动时的「退役目标清理」删除。

## 安装 / 卸载

管理器刷入 zip 即生效，**不需要重启手机**：

| 管理器 | 生效方式 |
|---|---|
| KernelSU / APatch | 走官方热安装（`MODULE_HOT_INSTALL_REQUEST` + `MODULE_HOT_RUN_SCRIPT=hotinstall.sh`），管理器替换完模块目录后直接执行它，规则与守护进程一次到位 |
| Magisk | 没有热安装接口：`customize.sh` fork 一个脱离会话的进程，等最终目录就绪后执行 `common/activate.sh` |
| 手动兜底 | 点模块卡片上的「执行」（`action.sh`），等价于重跑一次激活 |

本模块不使用 `system/` 覆盖层，所有手段都是运行时状态（iptables、appops、`pm disable`、hosts 的 bind mount、守护进程），这是它能跳过重启的原因。

> **排障**：如果管理器把模块标成「被禁用 / 待更新或待卸载」，那是安装被中断后留下的标记
> （`customize.sh` 在 `set -e` 下中途返回非 0 就会这样）。先看有什么区别：
> `ls /data/adb/modules/privacy_shield/ | grep -E 'disable|update|remove'`。
> 清标记再刷一次即可，不用重启手机：
> ```
> rm -f /data/adb/modules/privacy_shield/disable /data/adb/modules/privacy_shield/update
> ```
> 如果存在 `remove`（待卸载），重新刷入新版会覆盖它。

卸载仍按管理器规则在下次开机时执行 `uninstall.sh`：iptables 规则、appops、hosts 绑定、观察进程、被本模块禁用的包全部恢复。

## 结构

```
service.sh              守护：单实例锁 + 5s 自愈 + 完整对齐 + 自适应采样
common/firewall.sh      iptables/ip6tables/nft + UID 守卫
common/domains.sh       域名引擎：订阅解析 / 合并 / hosts 生成 / 挂载
common/dnsobs.sh        观察进程管理
common/dnsd.sh          观察脚本本体（tcpdump + 解析）
common/domapi.sh        域名层 API
common/api.sh           面板后端（status/series/events/export/apply/dom…）
common/activate.sh      免重启激活：停旧守护 -> 对齐规则 -> 起新守护
hotinstall.sh           KernelSU/APatch 热安装回调（MODULE_HOT_RUN_SCRIPT）
action.sh               模块卡片「执行」按钮：手动激活兜底
webroot/index.html      六页面板（Miuix 风格 · window.ksu.exec 桥）
```

## 免责

仅用于自有设备。拦截会削弱对应组件联网功能（反诈云端检测、网络定位精度等）。
