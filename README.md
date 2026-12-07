# 隐私护盾 · 组件上传拦截

针对小米/澎湃预装"采集型"组件的出站防火墙模块（Magisk / KernelSU / APatch）。

## 做了什么

1. **按 UID 拦截公网出站**（iptables / ip6tables，缺失时回落 nftables）
   - 放行局域网与 P2P 网段：小米互传、投屏、Wi-Fi Direct 照常可用
   - 只切断公网，上传照样被断
2. **共享系统 UID 守卫**：`uid < 10000`（system / radio / bluetooth / wifi / nfc / shell）一律跳过
   —— 这些是共享 UID，按 UID 拦会连带切断 `system_server`、`time_daemon`(NTP) 等整组进程
3. **appops 采集限制**：QUERY_ALL_PACKAGES / GET_USAGE_STATS / READ_PHONE_STATE / 定位
4. **快速自愈**：每 5 秒校验 REJECT 是否在位，被网络切换/系统重置清掉后立即补回
5. **自适应采样**：有流量 15 秒一次，空闲 120 秒一次，落盘累计包数与字节
6. **可选域名层**：hosts 片段封上报域名；hosts 已被其他模块接管时自动跳过，不打架

## 数据面板

管理器（APatch / KernelSU）模块页打开，也支持 PWA 添加到桌面：

- 近 10 分钟 / 近 1 小时 / 累计拦截包数与流量
- 趋势：24 小时 / 7 天 / 30 天（包数或流量）
- 每个目标：中文名、上传内容摘要、**上报端点**、最后尝试时间、24h 活跃分钟数
- 拦截事件：同一目标连续采样合并为一次事件（起止 + 持续 + 次数）
- 设置：局域放行、采集限制、拦截范围（全协议 / 443,80 / 443）、域名层、增删目标、CSV 导出
- 规则缺失超过阈值时面板顶部标红告警

数据文件：`/data/adb/modules/privacy_shield/stats/`
（`totals` 累计、`samples.csv` 逐次采样、`snap` 上轮计数器、`uids` 缓存、`health` 健康、`ports` 上次范围）
写不进模块目录时自动降级到 `/data/local/tmp/ps-stats`。

## 默认拦截目标

| 包 | 上传内容 |
|---|---|
| com.miui.guardprovider | 安全组件：反诈/云端检测上报 |
| com.mobiletools.systemhelper | 联通定制服务上报（dm.wo.com.cn） |
| com.miui.analytics | OneTrack 埋点：IMEI/OAID/机型 + 应用安装卸载清单 + WiFi/基站 → tracking.miui.com |
| com.miui.powerinsight | 耗电洞察：各应用使用时长/耗电/唤醒 + 系统日志 → power.pt.xiaomi.com |
| com.xiaomi.metoknlp | 网络定位：周边 WiFi/基站 + IMEI/OAID → 高德/百度/腾讯 |
| com.miui.securityadd | 安全中心插件上报 |
| com.miui.cloudbackup | 小米云备份 |

> com.qualcomm.qti.services.systemhelper 在配置里但 UID 为 1000，会被守卫自动跳过。

## 安装

Magisk / KernelSU / APatch 模块页刷入 zip，重启生效。升级直接覆盖（配置保留）。

## 卸载

模块页移除后重启：iptables 规则、appops、hosts 绑定都会清除，`stats/` 一并删除。

## 结构

```
module.prop          模块信息
service.sh           守护（单实例锁 + 5s 自愈 + 完整对齐 + 自适应采样）
common/config.sh     目标包与全部开关
common/firewall.sh   iptables/ip6tables/nft 适配 + UID 守卫 + 域名层
common/api.sh        面板后端（status/series/events/domain/export/set/add/remove）
webroot/index.html   数据面板（window.ksu.exec 桥，无 fetch）
webroot/{manifest.json,sw.js,icon.svg}  PWA 外壳
```

## 免责

仅用于自有设备。拦截会削弱对应组件的联网功能（如反诈云端检测、网络定位精度），请自行评估后使用。
