/* 隐私护盾 PWA Service Worker —— 只缓存外壳，数据永远走实时接口 */
var CACHE = "ps-shell-v1";
var FILES = ["index.html", "manifest.json", "icon.svg"];

self.addEventListener("install", function(e){
  e.waitUntil(caches.open(CACHE).then(function(c){
    return c.addAll(FILES).catch(function(){});
  }).then(function(){ return self.skipWaiting(); }));
});

self.addEventListener("activate", function(e){
  e.waitUntil(caches.keys().then(function(keys){
    return Promise.all(keys.map(function(k){ if (k !== CACHE) return caches.delete(k); }));
  }).then(function(){ return self.clients.claim(); }));
});

self.addEventListener("fetch", function(e){
  var url = e.request.url;
  if (e.request.method !== "GET") return;
  if (url.indexOf("index.html") > -1 || url.slice(-1) === "/"){
    e.respondWith(
      fetch(e.request).then(function(r){
        var copy = r.clone();
        caches.open(CACHE).then(function(c){ c.put("index.html", copy); });
        return r;
      }).catch(function(){ return caches.match("index.html"); })
    );
    return;
  }
  if (url.indexOf("manifest.json") > -1 || url.indexOf("icon.svg") > -1){
    e.respondWith(caches.match(e.request).then(function(r){ return r || fetch(e.request); }));
  }
});
