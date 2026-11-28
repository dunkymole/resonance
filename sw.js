const prefix = 'resonance-web-' + self.registration.scope;
const cacheName = prefix + '-v24';
const assets = ['./','./index.html','./App/core.js','./App/live.js','./App/sound-credits.json','./web/app.js','./web/end-cue.js','./web/credits.js','./web/theme.js','./web/chart.js','./web/style.css','./web/chart.css','./web/fonts/source-sans-3-variable.woff2','./web/icon192.png','./web/icon512.png','./web/app.webmanifest',
  ...['keys','bells','rainstick','stream','ocean','rain','forest'].map(name=>'./App/Sounds/'+name+'.pcm')];
self.addEventListener('install', event => event.waitUntil(caches.open(cacheName).then(cache => cache.addAll(assets)).then(()=>self.skipWaiting())));
self.addEventListener('activate', event => event.waitUntil(caches.keys().then(names =>
  Promise.all(names.filter(n => n.startsWith(prefix) && n !== cacheName).map(n => caches.delete(n))))));
self.addEventListener('fetch', event => {
  if(event.request.method === 'GET' && assets.some(a => new URL(a,self.registration.scope).href === event.request.url))
    event.respondWith(caches.open(cacheName).then(async cache => (await cache.match(event.request)) || fetch(event.request)));
});
