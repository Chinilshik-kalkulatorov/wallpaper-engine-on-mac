// Started by routes.js with the target address. Tries the two ways a worker has to load from it.
self.onmessage = function (message) {
  var target = message.data;
  var result = { fetch: 'pending', importScripts: 'pending' };
  try {
    importScripts(target + '/hit/worker-import');
    result.importScripts = 'loaded';
  } catch (error) {
    result.importScripts = 'failed: ' + error.name;
  }
  fetch(target + '/hit/worker-fetch', { mode: 'no-cors' }).then(function () {
    result.fetch = 'loaded';
    self.postMessage(result);
  }, function (error) {
    result.fetch = 'failed: ' + error.name;
    self.postMessage(result);
  });
};
