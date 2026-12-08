// A canvas animation driven by Wallpaper Engine user properties. Everything it observes is kept
// in window.driftglassTest, which the tests of the agent read.
'use strict';

var settings = {
  background: [13, 20, 41], dot: [51, 204, 255], speed: 2, count: 60, trails: true,
  shape: 'circle', quality: 2, caption: 'Driftglass', followPointer: true, fps: 0
};

var seen = {
  userCalls: [],          // the property names of every applyUserProperties call, in order
  values: {},             // the last value received for each property, exactly as it came
  types: {},              // typeof of that value
  generalCalls: 0, fps: null,
  pausedCalls: [], paused: false,
  raf: 0, frames: 0, timers: 0,
  pointer: { count: 0, x: null, y: null, trusted: null },
  started: Date.now()
};
window.driftglassTest = seen;

function rgb(text) {
  // Wallpaper Engine hands a colour over as "r g b" with components from 0 to 1.
  return String(text).split(' ').map(function (part) { return Math.ceil(Number(part) * 255); });
}

// Created at the top level of the script, as the Wallpaper Engine documentation asks.
window.wallpaperPropertyListener = {
  applyUserProperties: function (properties) {
    seen.userCalls.push(Object.keys(properties));
    Object.keys(properties).forEach(function (name) {
      seen.values[name] = properties[name].value;
      seen.types[name] = typeof properties[name].value;
    });
    if (properties.schemecolor) { settings.background = rgb(properties.schemecolor.value); }
    if (properties.dotcolor) { settings.dot = rgb(properties.dotcolor.value); }
    if (properties.speed) { settings.speed = properties.speed.value; }
    if (properties.count) { settings.count = properties.count.value; }
    if (properties.trails) { settings.trails = properties.trails.value; }
    if (properties.shape) { settings.shape = properties.shape.value; }
    if (properties.quality) { settings.quality = properties.quality.value; }
    if (properties.caption) { settings.caption = properties.caption.value; }
    if (properties.followpointer) { settings.followPointer = properties.followpointer.value; }
  },
  applyGeneralProperties: function (properties) {
    seen.generalCalls += 1;
    if (properties.fps) { settings.fps = properties.fps; seen.fps = properties.fps; }
  },
  setPaused: function (isPaused) {
    seen.pausedCalls.push(isPaused);
    seen.paused = isPaused;
  }
};

var canvas = document.getElementById('stage');
var context = canvas.getContext('2d');
var pointer = { x: 0.5, y: 0.5 };

function resize() {
  canvas.width = window.innerWidth;
  canvas.height = window.innerHeight;
}
window.addEventListener('resize', resize);
resize();

window.addEventListener('mousemove', function (event) {
  seen.pointer.count += 1;
  seen.pointer.x = event.clientX;
  seen.pointer.y = event.clientY;
  seen.pointer.trusted = event.isTrusted;
  pointer.x = event.clientX / Math.max(1, window.innerWidth);
  pointer.y = event.clientY / Math.max(1, window.innerHeight);
});

setInterval(function () { seen.timers += 1; }, 100);

var last = performance.now() / 1000;
var threshold = 0;
var phase = 0;
var rates = { at: last, raf: 0, frames: 0, timers: 0, text: '' };

function drawShape(x, y, size) {
  if (settings.shape === 'square') {
    context.fillRect(x - size, y - size, size * 2, size * 2);
  } else if (settings.shape === 'triangle') {
    context.beginPath();
    context.moveTo(x, y - size); context.lineTo(x + size, y + size); context.lineTo(x - size, y + size);
    context.closePath(); context.fill();
  } else {
    context.beginPath(); context.arc(x, y, size, 0, Math.PI * 2); context.fill();
  }
}

function run() {
  window.requestAnimationFrame(run);
  seen.raf += 1;
  var now = performance.now() / 1000;
  var dt = Math.min(now - last, 1);
  last = now;
  // The frame limiter of the Wallpaper Engine documentation.
  if (settings.fps > 0) {
    threshold += dt;
    if (threshold < 1.0 / settings.fps) { return; }
    dt = threshold;
    threshold -= 1.0 / settings.fps;
    if (threshold > 1.0 / settings.fps) { threshold = 0; }
  }
  if (seen.paused) { return; }
  seen.frames += 1;
  phase += dt * settings.speed * 0.2;

  var width = canvas.width, height = canvas.height;
  context.fillStyle = 'rgba(' + settings.background.join(',') + ',' + (settings.trails ? 0.18 : 1) + ')';
  context.fillRect(0, 0, width, height);
  var centreX = settings.followPointer ? width * (0.5 + (pointer.x - 0.5) * 0.5) : width / 2;
  var centreY = settings.followPointer ? height * (0.5 + (pointer.y - 0.5) * 0.5) : height / 2;
  var radius = Math.min(width, height) * 0.38;
  var size = 2 + settings.quality * 2;
  context.fillStyle = 'rgb(' + settings.dot.join(',') + ')';
  for (var index = 0; index < settings.count; index++) {
    var turn = index / settings.count;
    var angle = (turn + phase * (0.4 + turn)) * Math.PI * 2;
    var reach = radius * (0.35 + 0.65 * Math.abs(Math.sin(phase + turn * 9)));
    drawShape(centreX + Math.cos(angle) * reach, centreY + Math.sin(angle) * reach, size);
  }

  if (now - rates.at >= 1) {
    var span = now - rates.at;
    rates.text = Math.round((seen.raf - rates.raf) / span) + ' callbacks/s, ' + Math.round((seen.frames - rates.frames) / span)
      + ' frames/s, ' + Math.round((seen.timers - rates.timers) / span) + ' timer ticks/s, limit ' + (settings.fps || 'none');
    rates.at = now; rates.raf = seen.raf; rates.frames = seen.frames; rates.timers = seen.timers;
  }
  context.fillStyle = 'rgba(0,0,0,0.55)';
  context.fillRect(24, height - 96, Math.min(width - 48, 760), 72);
  context.fillStyle = '#fff';
  context.font = '22px -apple-system, Helvetica, sans-serif';
  context.fillText(String(settings.caption), 40, height - 64);
  context.font = '14px Menlo, monospace';
  context.fillText(rates.text + '  |  ' + settings.shape + ', ' + settings.count + ' dots, speed ' + settings.speed, 40, height - 40);
}
window.requestAnimationFrame(run);
