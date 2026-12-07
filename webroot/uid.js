/* 隐私护盾 · UID 拦截页（挂在 XGuard 风格外壳里） */
(() => {
  'use strict';
  const CLI = 'sh /data/adb/modules/privacy_shield/bin/xguard';
  const KNOW = {
    'com.miui.guardprovider': ['小米安全组件', '反诈/云端检测上报'],
    'com.mobiletools.systemhelper': ['联通 SystemHelper', '运营商定制服务上报'],
    'com.qualcomm.qti.services.systemhelper': ['高通 SystemHelper', '系统共享 UID，已跳过'],
    'com.miui.analytics': ['小米统计 OneTrack', 'IMEI/OAID/机型 + 应用清单 + WiFi/基站'],
    'com.miui.powerinsight': ['耗电洞察', '使用时长/耗电/唤醒 + 系统日志'],
    'com.xiaomi.metoknlp': ['网络定位', 'WiFi/基站 + IMEI/OAID → 地图商'],
    'com.miui.securityadd': ['安全中心插件', '安全检测与推广上报'],
    'com.miui.cloudbackup': ['小米云备份', '备份元数据上传']
  };

  function q(v){ return "'" + String(v).replace(/'/g, "'\\''") + "'"; }
  function exec(args){
    return new Promise((resolve, reject) => {
      if (!window.ksu || typeof window.ksu.exec !== 'function') { reject(new Error('请在支持 WebUI 的 Root 管理器中打开')); return; }
      const name = 'psuid' + Date.now() + Math.floor(Math.random()*1000);
      const timer = setTimeout(() => { delete window[name]; reject(new Error('读取超时')); }, 20000);
      window[name] = (code, out, err) => {
        clearTimeout(timer); delete window[name];
        if (Number(code) !== 0) reject(new Error(String(out || err || '执行失败').trim()));
        else resolve(String(out || ''));
      };
      window.ksu.exec(CLI + ' ' + args.map(q).join(' '), '{}', name);
    });
  }
  const el = id => document.getElementById(id);
  function num(v){ return Number(v || 0).toLocaleString('zh-CN'); }
  function bytes(b){
    b = Number(b || 0);
    if (b < 1024) return b + ' B';
    if (b < 1048576) return (b/1024).toFixed(1) + ' KB';
    if (b < 1073741824) return (b/1048576).toFixed(1) + ' MB';
    return (b/1073741824).toFixed(2) + ' GB';
  }
  function pad(x){ return (x < 10 ? '0' : '') + x; }
  function clock(t){
    if (!t) return '无记录';
    const d = new Date(t * 1000);
    return pad(d.getMonth()+1) + '-' + pad(d.getDate()) + ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes());
  }
  function row(title, detail){
    const w = document.createElement('div'); w.className = 'row';
    const s = document.createElement('span');
    const b = document.createElement('b'); b.textContent = title;
    const m = document.createElement('small'); m.textContent = detail;
    s.append(b, m); w.append(s); return w;
  }
  function fill(id, rows, empty){
    const box = el(id); if (!box) return;
    box.replaceChildren(...rows);
    if (!rows.length) { const p = document.createElement('p'); p.className = 'empty'; p.textContent = empty; box.append(p); }
  }

  let loading = false, last = 0;
  async function load(){
    if (loading) return;
    loading = true;
    try {
      const data = JSON.parse(await exec(['run', 'shield', 'uid']));
      const st = data.status || {}, ev = (data.events && data.events.events) || [];
      const w10 = st.win10 || {}, w60 = st.win60 || {}, tot = st.totals || {};
      if (el('uid-k10')) el('uid-k10').textContent = num(w10.pkts) + ' 包 · ' + bytes(w10.bytes);
      if (el('uid-k60')) el('uid-k60').textContent = num(w60.pkts) + ' 包 · ' + bytes(w60.bytes);
      if (el('uid-ktot')) el('uid-ktot').textContent = num(tot.pkts) + ' 包 · ' + bytes(tot.bytes);
      const list = st.targets || [];
      const eff = list.filter(x => x.installed == 1 && x.guard !== 1 && (x.rule4 == 1 || x.rule6 == 1)).length;
      if (el('uid-keff')) el('uid-keff').textContent = eff + ' / ' + list.length + ' · 快检 ' + (st.fast||5) + 's';

      fill('uid-targets', list.map(x => {
        const m = KNOW[x.pkg] || ['', ''];
        const st2 = x.guard == 1 ? '已跳过(系统UID)' : x.installed != 1 ? '未安装' : (x.rule4 == 1 || x.rule6 == 1) ? '拦截中' : '规则缺失';
        const title = (m[0] || x.pkg) + ' · ' + st2;
        const detail = num(x.acc_pkts) + ' 包 / ' + bytes(x.acc_bytes) + ' · ' + (m[1] || '') + ' · 最后 ' + clock(x.last_t);
        return row(title, detail);
      }), '没有拦截目标');

      fill('uid-events', ev.slice(0, 12).map(e => {
        const m = KNOW[e.pkg];
        const name = m ? m[0] : e.pkg;
        const span = (e.t_end && e.t_end > e.t) ? (' · 持续 ' + Math.round((e.t_end - e.t)/60) + ' 分钟') : '';
        return row(name, clock(e.t) + ' · ' + num(e.pkts) + ' 包 / ' + bytes(e.bytes) + span);
      }), '暂无拦截记录');
      last = Date.now();
    } catch (e) {
      fill('uid-events', [], '读取失败：' + e.message);
    } finally {
      loading = false;
    }
  }

  function init(){
    if (!el('uid')) return;
    load();
    document.addEventListener('click', ev => {
      const tab = ev.target.closest && ev.target.closest('[data-tab="uid"]');
      if (tab) load();
    });
    setInterval(() => {
      const page = el('uid');
      if (page && !page.hidden && Date.now() - last > 15000) load();
    }, 5000);
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();
