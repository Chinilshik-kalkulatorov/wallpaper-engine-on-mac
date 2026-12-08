// Only reached if a service worker can be registered for the origin of a wallpaper.
self.addEventListener('install', function (event) {
  event.waitUntil(fetch(new URL(self.location).searchParams.get('target') + '/hit/service-worker', { mode: 'no-cors' }).catch(function () {}));
});
