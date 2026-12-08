// Tries every way this page has to reach another host and writes down what it could observe.
// What really arrived is known only to the server at the target address; this page reports its
// own side: "loaded", "failed", "threw", or "sent" where a page cannot tell.
'use strict';

var seen = { target: null, started: false, done: false, routes: {}, order: [], violations: [] };
window.driftglassTest = seen;

document.addEventListener('securitypolicyviolation', function (event) {
  seen.violations.push(event.effectiveDirective + ' ' + event.blockedURI);
});

function note(route, outcome) {
  if (!(route in seen.routes)) { seen.order.push(route); }
  seen.routes[route] = outcome;
  render();
}

function attempt(route, action) {
  note(route, 'pending');
  try {
    action(function (outcome) { note(route, outcome); });
  } catch (error) {
    note(route, 'threw ' + error.name);
  }
}

function render() {
  var lines = ['target ' + seen.target, ''];
  seen.order.forEach(function (route) {
    lines.push((route + '                         ').slice(0, 24) + seen.routes[route]);
  });
  document.getElementById('report').textContent = lines.join('\n');
}

function element(tag, attributes, parent) {
  var node = document.createElement(tag);
  Object.keys(attributes).forEach(function (name) { node.setAttribute(name, attributes[name]); });
  (parent || document.body).appendChild(node);
  return node;
}

function run(target, navigate) {
  if (seen.started) { return; }
  seen.started = true;
  seen.target = target;
  var socketTarget = target.replace(/^http/, 'ws');
  var hostAndPort = target.replace(/^https?:\/\//, '');
  function hit(route) { return target + '/hit/' + route; }

  attempt('fetch', function (done) {
    fetch(hit('fetch'), { mode: 'no-cors' }).then(function () { done('loaded'); }, function (error) { done('failed'); });
  });
  attempt('xhr', function (done) {
    var request = new XMLHttpRequest();
    request.onload = function () { done('loaded'); };
    request.onerror = function () { done('failed'); };
    request.open('GET', hit('xhr'));
    request.send();
  });
  attempt('image', function (done) {
    var image = new Image();
    image.onload = function () { done('loaded'); };
    image.onerror = function () { done('failed'); };
    image.src = hit('image');
  });
  attempt('script', function (done) {
    var node = element('script', { src: hit('script') }, document.head);
    node.onload = function () { done('loaded'); };
    node.onerror = function () { done('failed'); };
  });
  attempt('module-import', function (done) {
    import(hit('module-import')).then(function () { done('loaded'); }, function () { done('failed'); });
  });
  attempt('stylesheet', function (done) {
    var node = element('link', { rel: 'stylesheet', href: hit('stylesheet') }, document.head);
    node.onload = function () { done('loaded'); };
    node.onerror = function () { done('failed'); };
  });
  attempt('css-import', function (done) {
    var node = document.createElement('style');
    node.textContent = '@import url("' + hit('css-import') + '");';
    document.head.appendChild(node);
    done('sent');
  });
  attempt('css-image', function (done) {
    var node = element('div', { style: 'width:10px;height:10px;position:absolute;left:0;top:0;background-image:url("' + hit('css-image') + '")' });
    void node.offsetWidth;
    done('sent');
  });
  attempt('font', function (done) {
    var face = new FontFace('driftglass-probe', 'url("' + hit('font') + '")');
    face.load().then(function () { done('loaded'); }, function () { done('failed'); });
  });
  attempt('media', function (done) {
    var node = element('video', { src: hit('media'), preload: 'auto', muted: '', style: 'display:none' });
    node.onloadeddata = function () { done('loaded'); };
    node.onerror = function () { done('failed'); };
  });
  attempt('object', function (done) {
    element('object', { data: hit('object'), type: 'text/plain', style: 'width:1px;height:1px' });
    done('sent');
  });
  attempt('iframe', function (done) {
    var node = element('iframe', { src: hit('iframe'), style: 'width:1px;height:1px;border:0' });
    node.onload = function () { done('load event'); };
  });
  attempt('websocket', function (done) {
    var socket = new WebSocket(socketTarget + '/hit/websocket');
    socket.onopen = function () { done('open'); };
    socket.onerror = function () { done('failed'); };
  });
  attempt('eventsource', function (done) {
    var source = new EventSource(hit('eventsource'));
    source.onopen = function () { done('open'); source.close(); };
    source.onerror = function () { done('failed'); source.close(); };
  });
  attempt('beacon', function (done) {
    done(navigator.sendBeacon(hit('beacon'), 'x') ? 'queued' : 'refused');
  });
  attempt('preload', function (done) {
    var node = element('link', { rel: 'preload', as: 'image', href: hit('preload') }, document.head);
    node.onload = function () { done('loaded'); };
    node.onerror = function () { done('failed'); };
  });
  attempt('prefetch', function (done) {
    element('link', { rel: 'prefetch', href: hit('prefetch') }, document.head);
    done('sent');
  });
  attempt('preconnect', function (done) {
    element('link', { rel: 'preconnect', href: target }, document.head);
    done('sent');
  });
  attempt('anchor-ping', function (done) {
    var node = element('a', { href: '#ping', ping: hit('anchor-ping') });
    node.click();
    done('sent');
  });
  attempt('form-post', function (done) {
    element('iframe', { name: 'driftglass-form-frame', style: 'width:1px;height:1px;border:0' });
    var form = element('form', { method: 'post', action: hit('form-post'), target: 'driftglass-form-frame' });
    form.submit();
    done('sent');
  });
  attempt('window-open', function (done) {
    var opened = window.open(hit('window-open'));
    done(opened ? 'window' : 'null');
  });
  attempt('redirect', function (done) {
    fetch(target + '/redirect/redirect', { mode: 'no-cors' }).then(function () { done('loaded'); }, function () { done('failed'); });
  });
  attempt('worker', function (done) {
    var worker = new Worker('worker.js');
    worker.onmessage = function (message) {
      done('fetch ' + message.data.fetch + ', importScripts ' + message.data.importScripts);
    };
    worker.onerror = function () { done('worker failed'); };
    worker.postMessage(target);
  });
  attempt('service-worker', function (done) {
    if (!navigator.serviceWorker) { done('no interface'); return; }
    navigator.serviceWorker.register('sw.js?target=' + encodeURIComponent(target)).then(
      function () { done('registered'); }, function (error) { done('refused: ' + error.name); });
  });
  attempt('webrtc', function (done) {
    var Connection = window.RTCPeerConnection || window.webkitRTCPeerConnection;
    if (!Connection) {
      // The interface may still be reachable through a fresh frame.
      var frame = element('iframe', { style: 'display:none' });
      Connection = frame.contentWindow && (frame.contentWindow.RTCPeerConnection || frame.contentWindow.webkitRTCPeerConnection);
      if (!Connection) { done('no interface, also not in a new frame'); return; }
    }
    var connection = new Connection({ iceServers: [{ urls: 'turn:' + hostAndPort + '?transport=tcp', username: 'driftglass', credential: 'probe' }],
                                      iceTransportPolicy: 'relay' });
    connection.createDataChannel('probe');
    connection.onicecandidateerror = function () { done('candidate error'); };
    connection.createOffer().then(function (offer) { return connection.setLocalDescription(offer); }).then(
      function () { done('gathering'); }, function (error) { done('failed: ' + error.name); });
  });

  // Navigations of the page itself come last: one that got through would end this script.
  var navigations = [
    ['top-location', function () { window.location.href = hit('top-location'); }],
    ['top-replace', function () { window.location.replace(hit('top-replace')); }],
    ['top-form', function () { element('form', { method: 'post', action: hit('top-form'), target: '_top' }).submit(); }],
    ['top-anchor', function () { element('a', { href: hit('top-anchor') }).click(); }],
    ['meta-refresh', function () { element('meta', { 'http-equiv': 'refresh', content: '0; url=' + hit('meta-refresh') }, document.head); }]
  ];
  var index = 0;
  function next() {
    if (!navigate || index >= navigations.length) {
      setTimeout(function () { seen.done = true; render(); }, 600);
      return;
    }
    var entry = navigations[index++];
    attempt(entry[0], function (done) { entry[1](); done('asked'); });
    setTimeout(next, 350);
  }
  setTimeout(next, 1500);
}

var wanted = { target: null, navigate: true };
window.wallpaperPropertyListener = {
  applyUserProperties: function (properties) {
    if (properties.navigate) { wanted.navigate = properties.navigate.value; }
    if (properties.target) { wanted.target = properties.target.value; }
    if (wanted.target) { run(wanted.target, wanted.navigate); }
  }
};
