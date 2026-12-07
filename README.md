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

## 面板（玻璃风格）

底部四页，深浅色跟随系统：

| 页 | 内容 |
|---|---|
| 概览 | 近 10 分钟 / 1 小时 / 累计拦截、域名规则数、趋势（24h/7d/30d）、最近拦截、实时域名 |
| 拦截 | 每目标上报端点、最后尝试时间、24h 活跃分钟、规则状态 |
| 域名 | 引擎状态、规则源开关与更新、自定义黑白名单、实时域名一键封禁 |
| 设置 | 局域网放行、采集限制、拦截范围（全协议 / 443,80 / 443）、观察开关、目标管理、CSV 导出 |

## 默认拦截目标

| 包 | 上传内容 |
|---|---|
| com.miui.guardprovider | 安全组件：反诈/云端检测上报 |
| com.mobiletools.systemhelper | 联通定制服务上报（dm.wo.com.cn） |
| com.miui.analytics | OneTrack：IMEI/OAID/机型 + 应用安装卸载清单 + WiFi/基站 |
| com.miui.powerinsight | 耗电洞察：使用时长/耗电/唤醒 + 系统日志 |
| com.xiaomi.metoknlp | 网络定位：周边 WiFi/基站 → 高德/百度/腾讯 |
| com.miui.securityadd | 安全中心插件上报 |
| com.miui.cloudbackup | 小米云备份 |

> `com.qualcomm.qti.services.systemhelper` 在配置里，但 UID=1000，被守卫跳过。

## 安装 / 卸载

管理器刷入 zip，重启生效；升级覆盖即可（配置与规则保留）。
卸载后重启：iptables 规则、appops、hosts 绑定、观察进程全部清除。

## 结构

```
service.sh              守护：单实例锁 + 5s 自愈 + 完整对齐 + 自适应采样
common/firewall.sh      iptables/ip6tables/nft + UID 守卫
common/domains.sh       域名引擎：订阅解析 / 合并 / hosts 生成 / 挂载
common/dnsobs.sh        观察进程管理
common/dnsd.sh          观察脚本本体（tcpdump + 解析）
common/domapi.sh        域名层 API
common/api.sh           面板后端（status/series/events/export/dom…）
webroot/index.html      玻璃风格面板（window.ksu.exec 桥）
```

## 免责

仅用于自有设备。拦截会削弱对应组件联网功能（反诈云端检测、网络定位精度等）。
