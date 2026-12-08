import AgentCore
import Foundation

/// The JavaScript the agent puts into a web wallpaper, and the snippets it evaluates there.
///
/// There is no script bridge for the page: it gets no message handler and cannot call native
/// code. Nor does the agent evaluate script in a running page, because WebKit runs such a script
/// as a user gesture (`WebCourier`): the injected scripts ask the agent for work, from a script
/// world the page cannot reach, and the work is one of a fixed list of operations (`Operation`).
enum WebScripts {
    /// Name of the script world the page cannot reach. The blocked-request counter lives there.
    static let monitorWorldName = "driftglass-monitor"

    /// Injected into the main frame at document start, in the page's own world.
    ///
    /// `wallpaperRegisterAudioListener` (increment 6): every function a page registers is kept
    /// and called by `audio(values)` with a plain array of 128 numbers of its own; the agent
    /// reaches that through `pageOperations` (the courier), never by evaluating script, so a
    /// call is no user gesture. The courier is told once a listener exists (`watchAudio`).
    ///
    /// The registration functions of Wallpaper Engine's media integration, and the request for
    /// a random file of a directory property: accepted, remembered and never answered. Feeding
    /// them an empty media session or a made-up file would be pretending, so the agent only
    /// notes that the page asked (it shows in the status).
    static let wallpaperAPI = """
    (function () {
      'use strict';
      if (window.__driftglassWallpaperAPI) { return; }
      var names = ['wallpaperRegisterAudioListener', 'wallpaperRegisterMediaStatusListener',
                   'wallpaperRegisterMediaPropertiesListener', 'wallpaperRegisterMediaThumbnailListener',
                   'wallpaperRegisterMediaPlaybackListener', 'wallpaperRegisterMediaTimelineListener',
                   'wallpaperRequestRandomFileForProperty'];
      var calls = {};
      var remembered = {};
      var listeners = [], watchers = [], deliveries = 0;
      var slice = Array.prototype.slice, call = Function.prototype.call;
      // Round 2 of 1.0.0: the files of a preset's folder property, by property name, as the
      // agent listed them. A request for a random file of such a property is answered from
      // the list; one for a property without a list stays unanswered, as before.
      var directories = Object.create(null), waiting = [], randomAnswers = 0;
      function answerRandom(property, callback) {
        var files = directories[property];
        if (!files || !files.length || typeof callback !== 'function') { return false; }
        var file = files[Math.floor(Math.random() * files.length)];
        randomAnswers += 1;
        setTimeout(function () { call.call(callback, window, property, file); }, 0);
        return true;
      }
      names.forEach(function (name) {
        calls[name] = 0;
        window[name] = function () {
          calls[name] += 1;
          remembered[name] = slice.call(arguments);
          if (name === 'wallpaperRequestRandomFileForProperty' && !answerRandom(arguments[0], arguments[1])
              && waiting.length < 64) {
            waiting.push([arguments[0], arguments[1]]);
          }
          if (name === 'wallpaperRegisterAudioListener' && typeof arguments[0] === 'function'
              && listeners.indexOf(arguments[0]) < 0) {
            listeners.push(arguments[0]);
            watchers.forEach(function (watcher) { try { watcher(); } catch (error) {} });
          }
        };
      });
      // The constants a playback listener would compare against. No event is ever delivered.
      window.wallpaperMediaIntegration = Object.freeze({ PLAYBACK_STOPPED: 0, PLAYBACK_PLAYING: 1, PLAYBACK_PAUSED: 2 });
      Object.defineProperty(window, '__driftglassWallpaperAPI', {
        value: Object.freeze({
          calls: function () { return JSON.stringify(calls); },
          // Each listener gets an array of its own, so that one that changes it changes nothing
          // for another. A listener that throws does not keep the others from their values.
          audio: function (values) {
            deliveries += 1;
            for (var index = 0; index < listeners.length; index += 1) {
              var copy = slice.call(values);
              try { call.call(listeners[index], window, copy); } catch (error) { setTimeout(function () { throw error; }, 0); }
            }
            return listeners.length;
          },
          audioState: function () { return JSON.stringify({ listeners: listeners.length, deliveries: deliveries }); },
          // The files of a folder property (addresses relative to the page). Requests for a
          // random file that came before the list are answered now.
          setDirectory: function (property, files) {
            directories[property] = slice.call(files);
            var still = [];
            waiting.forEach(function (entry) { if (!answerRandom(entry[0], entry[1])) { still.push(entry); } });
            waiting = still;
            return files.length;
          },
          randomAnswers: function () { return randomAnswers; },
          watchAudio: function (watcher) {
            if (typeof watcher !== 'function') { return; }
            watchers.push(watcher);
            if (listeners.length) { try { watcher(); } catch (error) {} }
          }
        }),
        enumerable: false, writable: false, configurable: false
      });
    })();
    """

    /// Injected into every frame at document start, in the page's own world (round 2 of 1.0.0).
    ///
    /// Wallpaper Engine hands a page the value of a `file` property as a path, and its guide
    /// tells authors to load it as `'file:///' + value`. WebKit refuses a `file:` address for a
    /// page of another scheme before any handler is asked. The agent hands the page a preset's
    /// file as an address relative to the page (`files/picture.png`, `directories/…`), so the
    /// page builds `file:///files/picture.png`; this script turns exactly such addresses, a
    /// `file:` address whose path begins with `files/` or `directories/`, into the page's own
    /// origin, where the item scheme answers them from the item folder and then from the
    /// preset's folder. Every other `file:` address is left as it is and stays refused.
    ///
    /// It catches the address where a page puts it: the `src` and `poster` of pictures and media
    /// (also of ones that are in no document yet), `setAttribute`, style declarations
    /// (`setProperty`, `cssText`, the properties themselves where WebKit has them as accessors),
    /// `fetch`, `XMLHttpRequest.open` and `new Audio(...)`; an observer of the document catches
    /// what gets there another way (markup that is parsed, a style attribute).
    static let presetAddresses = """
    (function () {
      'use strict';
      if (window.__driftglassPresetAddresses) { return; }
      var whole = /^\\s*file:\\/{1,3}((?:files|directories|~user)\\/[^\\s]*)\\s*$/i;
      var inStyle = /url\\(\\s*(['"]?)file:\\/{1,3}((?:files|directories|~user)\\/[^'")]*)\\1\\s*\\)/gi;
      var base = location.protocol + '//' + location.host + '/';
      var count = 0;
      function address(value) {
        if (typeof value !== 'string' || value.length > 4096) { return value; }
        var match = whole.exec(value);
        if (!match) { return value; }
        count += 1;
        return base + match[1];
      }
      function style(value) {
        if (typeof value !== 'string' || value.indexOf('file:') < 0) { return value; }
        return value.replace(inStyle, function (all, quote, rest) {
          count += 1;
          return 'url(' + quote + base + rest + quote + ')';
        });
      }
      function wrap(prototype, name, map) {
        var found = prototype && Object.getOwnPropertyDescriptor(prototype, name);
        if (!found || !found.set || !found.configurable) { return false; }
        var set = found.set;
        Object.defineProperty(prototype, name, {
          get: found.get, enumerable: found.enumerable, configurable: true,
          set: function (value) { return set.call(this, map(value)); }
        });
        return true;
      }
      [[window.HTMLImageElement, 'src'], [window.HTMLMediaElement, 'src'], [window.HTMLSourceElement, 'src'],
       [window.HTMLVideoElement, 'poster']].forEach(function (entry) {
        if (entry[0]) { wrap(entry[0].prototype, entry[1], address); }
      });
      var setAttribute = Element.prototype.setAttribute;
      Element.prototype.setAttribute = function (name, value) {
        var lower = typeof name === 'string' ? name.toLowerCase() : '';
        if (lower === 'src' || lower === 'poster') { value = address(value); }
        else if (lower === 'style') { value = style(value); }
        return setAttribute.call(this, name, value);
      };
      if (window.CSSStyleDeclaration) {
        var declaration = CSSStyleDeclaration.prototype, setProperty = declaration.setProperty;
        declaration.setProperty = function (name, value, priority) {
          return setProperty.call(this, name, style(value), priority === undefined ? '' : priority);
        };
        ['cssText', 'background', 'backgroundImage', 'background-image', 'borderImage', 'borderImageSource', 'listStyleImage',
         'maskImage', 'webkitMaskImage', 'content', 'cursor'].forEach(function (name) { wrap(declaration, name, style); });
      }
      if (typeof window.fetch === 'function') {
        var fetch = window.fetch;
        window.fetch = function (input, init) { return fetch.call(this, address(input), init); };
      }
      if (window.XMLHttpRequest) {
        var open = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function (method, url) {
          var rest = Array.prototype.slice.call(arguments, 2);
          return open.apply(this, [method, address(url)].concat(rest));
        };
      }
      if (typeof window.Audio === 'function') {
        var NativeAudio = window.Audio;
        var Audio = function (source) { return arguments.length ? new NativeAudio(address(source)) : new NativeAudio(); };
        Audio.prototype = NativeAudio.prototype;
        window.Audio = Audio;
      }
      // What reaches the document another way: parsed markup, an attribute set by a library
      // that kept its own reference to `setAttribute`.
      function look(element) {
        if (!element || element.nodeType !== 1) { return; }
        ['src', 'poster'].forEach(function (name) {
          var value = element.getAttribute(name);
          if (value) { var turned = address(value); if (turned !== value) { setAttribute.call(element, name, turned); } }
        });
        var inline = element.getAttribute('style');
        if (inline && inline.indexOf('file:') >= 0) {
          var turnedStyle = style(inline);
          if (turnedStyle !== inline) { setAttribute.call(element, 'style', turnedStyle); }
        }
      }
      try {
        new MutationObserver(function (records) {
          records.forEach(function (record) {
            if (record.type === 'attributes') { look(record.target); return; }
            Array.prototype.forEach.call(record.addedNodes, function (node) {
              look(node);
              if (node.nodeType === 1 && node.querySelectorAll) {
                Array.prototype.forEach.call(node.querySelectorAll('[src],[poster],[style]'), look);
              }
            });
          });
        }).observe(document, { subtree: true, childList: true, attributes: true, attributeFilter: ['src', 'poster', 'style'] });
      } catch (error) {}
      Object.defineProperty(window, '__driftglassPresetAddresses', {
        value: Object.freeze({ count: function () { return count; } }),
        enumerable: false, writable: false, configurable: false
      });
    })();
    """

    /// Injected into every frame at document start, in the page's own world: location requests
    /// are answered with "permission denied", and camera, microphone and screen requests with a
    /// NotAllowedError, before WebKit is asked at all. (WebKit's own answer for the media requests,
    /// through the delegate's deny, depends on the privacy state of the process: on 2026-12-02 a
    /// request in a test process stayed unanswered for 15 s and more. The page-side refusal answers
    /// at once whatever that state is, and nothing can ever reach the privacy prompt.)
    static let refusals = """
    (function () {
      'use strict';
      function denied() {
        return { code: 1, message: 'Location is not available to wallpapers', PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3 };
      }
      function refuse(success, failure) {
        if (typeof failure === 'function') { setTimeout(function () { failure(denied()); }, 0); }
      }
      var shim = Object.freeze({
        getCurrentPosition: function (success, failure) { refuse(success, failure); },
        watchPosition: function (success, failure) { refuse(success, failure); return 0; },
        clearWatch: function () {}
      });
      try {
        Object.defineProperty(Navigator.prototype, 'geolocation', { get: function () { return shim; }, enumerable: true, configurable: false });
      } catch (error) {}
      function mediaRefused() {
        var text = 'Camera, microphone and screen are not available to wallpapers';
        try { return new DOMException(text, 'NotAllowedError'); }
        catch (error) { var made = new Error(text); made.name = 'NotAllowedError'; return made; }
      }
      if (typeof MediaDevices !== 'undefined' && MediaDevices.prototype) {
        ['getUserMedia', 'getDisplayMedia'].forEach(function (name) {
          try {
            Object.defineProperty(MediaDevices.prototype, name, {
              value: function () { return Promise.reject(mediaRefused()); },
              writable: false, enumerable: true, configurable: false
            });
          } catch (error) {}
        });
      }
      ['getUserMedia', 'webkitGetUserMedia'].forEach(function (name) {
        try {
          Object.defineProperty(Navigator.prototype, name, {
            value: function (constraints, success, failure) {
              if (typeof failure === 'function') { setTimeout(function () { failure(mediaRefused()); }, 0); }
            },
            writable: false, enumerable: false, configurable: false
          });
        } catch (error) {}
      });
    })();
    """

    /// Injected into every frame at document start, in the page's own world, while the network is
    /// off. A peer connection reaches other hosts (STUN and TURN servers) outside of anything a
    /// content rule list or a Content-Security-Policy sees, and WebKit has no public switch for
    /// it, so the interface is taken away from the page.
    static let noPeerConnections = """
    (function () {
      'use strict';
      ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCDataChannel', 'RTCSessionDescription', 'RTCIceCandidate',
       'RTCRtpSender', 'RTCRtpReceiver', 'RTCRtpTransceiver'].forEach(function (name) {
        try { Object.defineProperty(window, name, { value: undefined, writable: false, enumerable: false, configurable: false }); } catch (error) {}
      });
    })();
    """

    /// Injected into every frame at document start, in the monitor world. The page cannot read
    /// or change what it counts, and cannot remove its listeners.
    ///
    /// It counts the requests the Content-Security-Policy stopped, by host name.
    ///
    /// In the main frame it also stops navigations that would leave the item before they start,
    /// through the Navigation API (`window.navigation`) where WebKit has it. The agent's
    /// navigation delegate refuses the same navigations, but only after WebKit has prepared them,
    /// and for a clicked link that preparation includes opening a connection to the other host
    /// (measured, see NOTES.md).
    ///
    /// In every frame it cancels the click on a link that leads out of the item (`itemHost`),
    /// in the capture phase on `window`, so before the link's own activation runs: a link whose
    /// click is cancelled opens no connection (measured). A link that is not in the document
    /// (`a.click()` on a detached element) sends its click to nobody but itself, so this listener
    /// cannot see it; such a click still opens a bare connection (NOTES.md).
    static func blockedRequestMonitor(itemHost: String) -> String {
        """
        (function (itemHost) {
          'use strict';
          if (globalThis.__driftglassBlocked) { return; }
        \(blockedRequestMonitorBody)
        })(\(literal(itemHost)));
        """
    }

    private static let blockedRequestMonitorBody = """
      function Counter() { this.total = 0; this.hosts = Object.create(null); this.distinct = 0; }
      Counter.prototype.add = function (host) {
        this.total += 1;
        if (!(host in this.hosts)) {
          if (this.distinct >= 64) { host = '(other hosts)'; }
          if (!(host in this.hosts)) { this.hosts[host] = 0; this.distinct += 1; }
        }
        this.hosts[host] += 1;
      };
      function hostOf(text) {
        try {
          var parsed = new URL(String(text || ''));
          return parsed.hostname || parsed.protocol || String(text) || '(unknown)';
        } catch (error) {
          return String(text || '(unknown)').slice(0, 80);
        }
      }
      var requests = new Counter();
      var navigations = new Counter();
      document.addEventListener('securitypolicyviolation', function (event) {
        // Only the engine's own reports: an event a script made up is not counted.
        if (event.isTrusted) { requests.add(hostOf(event.blockedURI)); }
      }, true);
      var guarded = false;
      if (window.top === window && window.navigation && typeof window.navigation.addEventListener === 'function') {
        guarded = true;
        window.navigation.addEventListener('navigate', function (event) {
          var destination;
          try { destination = new URL(event.destination.url); } catch (error) { return; }
          if (destination.protocol === location.protocol && destination.host === location.host) { return; }
          if (!event.cancelable) { return; }
          event.preventDefault();
          navigations.add(hostOf(event.destination.url));
        });
      }
      function linkOf(event) {
        var path = typeof event.composedPath === 'function' ? event.composedPath() : [event.target];
        for (var index = 0; index < path.length; index += 1) {
          var node = path[index];
          if (node && (node.localName === 'a' || node.localName === 'area') && typeof node.getAttribute === 'function'
              && node.getAttribute('href') !== null) { return node; }
        }
        return null;
      }
      window.addEventListener('click', function (event) {
        if (!event.cancelable || event.defaultPrevented) { return; }
        var link = linkOf(event);
        if (!link) { return; }
        var destination;
        try { destination = new URL(link.getAttribute('href'), document.baseURI); } catch (error) { return; }
        if (destination.protocol === 'javascript:') { return; }
        if (destination.protocol === 'dgitem:' && destination.host === itemHost) { return; }
        event.preventDefault();
        navigations.add(hostOf(destination.href));
      }, true);
      globalThis.__driftglassBlocked = function () {
        return JSON.stringify({ total: requests.total, hosts: requests.hosts, guarded: guarded,
                                navigations: navigations.total, navigationHosts: navigations.hosts });
      };
    """

    /// Injected into every frame at document start, in the page's own world: the two playback
    /// options a page can be held to without a private WebKit switch.
    ///
    /// **Volume.** WebKit has no public call for the loudness of a page, so the page's own
    /// sound sources are turned down. The `volume` of every media element becomes the value the
    /// page set times the factor (the page still reads back its own value), and every connection
    /// of a Web Audio graph to a context's destination goes through one gain node per context
    /// that carries the factor. An element that feeds a Web Audio graph is left at the page's
    /// value, so that the factor is applied once.
    ///
    /// **Frame rate.** `requestAnimationFrame` callbacks are collected and run on the display
    /// ticks that keep the page at or below the limit (the average over ticks is the limit, so 24
    /// on a 60 Hz display alternates between two and three ticks). What a page draws from timers
    /// or CSS animations is not held back by this.
    ///
    /// `window.__driftglassPlayback` is how the agent changes the two values and reads what the
    /// script did: `setVolume(v)`, `setFrameLimit(n)`, `state()`.
    static func playback(volume: Double, frameLimit: Int) -> String {
        playbackBody.replacingOccurrences(of: "__VOLUME__", with: String(min(1, max(0, volume))))
            .replacingOccurrences(of: "__LIMIT__", with: String(max(1, frameLimit)))
    }

    private static let playbackBody = """
    (function () {
      'use strict';
      var root = (typeof window !== 'undefined') ? window : globalThis;
      if (root.__driftglassPlayback) { return; }
      var master = __VOLUME__, limit = __LIMIT__;
      function clamp(value) { return value < 0 ? 0 : (value > 1 ? 1 : value); }
      // A frame of the page starts with the factor its parent has now: the page's factor
      // changes while it runs (the option volume, a silence by rule), and this script's own
      // number is the one of the load.
      try {
        if (root.parent && root.parent !== root && root.parent.__driftglassPlayback) {
          var inherited = Number(root.parent.__driftglassPlayback.volume());
          if (inherited >= 0 && inherited <= 1) { master = inherited; }
        }
      } catch (error) {}
      function alive(list) {
        var kept = [];
        for (var i = 0; i < list.length; i += 1) { var item = list[i].deref(); if (item) { kept.push(item); } }
        return kept;
      }

      // Volume: media elements.
      var elements = [], own = new WeakMap(), routed = new WeakSet();
      var proto = root.HTMLMediaElement && root.HTMLMediaElement.prototype;
      var native = proto && Object.getOwnPropertyDescriptor(proto, 'volume');
      var usable = !!(native && native.get && native.set && typeof WeakRef === 'function');
      function apply(element) {
        var value = own.has(element) ? own.get(element) : 1;
        try { native.set.call(element, clamp(value * (routed.has(element) ? 1 : master))); } catch (error) {}
      }
      function track(element) {
        if (own.has(element)) { return; }
        var value = 1;
        try { value = native.get.call(element); } catch (error) {}
        own.set(element, value);
        elements.push(new WeakRef(element));
      }
      if (usable) {
        Object.defineProperty(proto, 'volume', {
          configurable: true, enumerable: native.enumerable,
          get: function () { return own.has(this) ? own.get(this) : native.get.call(this); },
          set: function (value) {
            var number = Number(value);
            // Out of range: the engine's own setter throws its own error.
            if (!(number >= 0 && number <= 1)) { native.set.call(this, value); return; }
            if (!own.has(this)) { elements.push(new WeakRef(this)); }
            own.set(this, number);
            apply(this);
          }
        });
        var play = proto.play;
        proto.play = function () { track(this); apply(this); return play.apply(this, arguments); };
        if (typeof document !== 'undefined' && document.addEventListener) {
          var seen = function (event) {
            var target = event.target;
            if (target && root.HTMLMediaElement && target instanceof root.HTMLMediaElement) { track(target); apply(target); }
          };
          document.addEventListener('loadstart', seen, true);
          document.addEventListener('play', seen, true);
        }
      }

      // Volume: Web Audio. Everything that is connected to a destination goes through one gain.
      var contexts = [], gains = new WeakMap();
      var nodeProto = root.AudioNode && root.AudioNode.prototype;
      if (nodeProto && root.AudioDestinationNode && typeof WeakRef === 'function') {
        var connect = nodeProto.connect, disconnect = nodeProto.disconnect;
        var gainFor = function (context) {
          var gain = gains.get(context);
          if (!gain) {
            gain = context.createGain();
            gain.gain.value = master;
            connect.call(gain, context.destination);
            gains.set(context, gain);
            contexts.push(new WeakRef(context));
          }
          return gain;
        };
        nodeProto.connect = function (target) {
          if (target instanceof root.AudioDestinationNode) {
            var args = Array.prototype.slice.call(arguments);
            args[0] = gainFor(target.context);
            connect.apply(this, args);
            return target;
          }
          return connect.apply(this, arguments);
        };
        nodeProto.disconnect = function (target) {
          if (target instanceof root.AudioDestinationNode && gains.get(target.context)) {
            var args = Array.prototype.slice.call(arguments);
            args[0] = gains.get(target.context);
            return disconnect.apply(this, args);
          }
          return disconnect.apply(this, arguments);
        };
        var contextProto = root.AudioContext && root.AudioContext.prototype;
        var source = contextProto && contextProto.createMediaElementSource;
        if (source && usable) {
          contextProto.createMediaElementSource = function (element) {
            // Its sound goes through the graph from now on, and through the graph's gain.
            if (element) { track(element); routed.add(element); apply(element); }
            return source.apply(this, arguments);
          };
        }
      }

      // Frame rate: animation-frame callbacks run on the ticks that keep the page at the limit.
      var nativeRequest = root.requestAnimationFrame ? root.requestAnimationFrame.bind(root) : null;
      var queue = new Map(), nextIdentifier = 1, pending = false, last = -Infinity, ran = [];
      function pump(time) {
        pending = false;
        if (!queue.size) { return; }
        var interval = 1000 / limit;
        if (time - last >= interval - 1) {
          // The phase is kept, so that the average over ticks is the limit; after a pause it starts anew.
          last = (time - last >= 2 * interval) ? time : last + interval;
          var run = queue;
          queue = new Map();
          ran.push(time);
          while (ran.length > 1 && time - ran[0] > 1000) { ran.shift(); }
          run.forEach(function (callback) {
            try { callback(time); } catch (error) { setTimeout(function () { throw error; }, 0); }
          });
        }
        if (queue.size && !pending) { pending = true; nativeRequest(pump); }
      }
      if (nativeRequest) {
        root.requestAnimationFrame = function (callback) {
          if (typeof callback !== 'function') { return nativeRequest(callback); }
          var identifier = nextIdentifier;
          nextIdentifier += 1;
          queue.set(identifier, callback);
          if (!pending) { pending = true; nativeRequest(pump); }
          return identifier;
        };
        root.cancelAnimationFrame = function (identifier) { queue.delete(identifier); };
      }

      Object.defineProperty(root, '__driftglassPlayback', {
        value: Object.freeze({
          setVolume: function (value) {
            master = clamp(Number(value) || 0);
            if (usable) { elements = elements.filter(function (ref) { return !!ref.deref(); }); alive(elements).forEach(apply); }
            contexts = contexts.filter(function (ref) { return !!ref.deref(); });
            alive(contexts).forEach(function (context) { var gain = gains.get(context); if (gain) { gain.gain.value = master; } });
            // The frames of the page follow (the ones of the item itself; another origin's
            // cannot be reached and keeps what it was loaded with).
            try {
              for (var index = 0; index < root.frames.length; index += 1) {
                try {
                  var inner = root.frames[index].__driftglassPlayback;
                  if (inner && inner !== root.__driftglassPlayback) { inner.setVolume(master); }
                } catch (error) {}
              }
            } catch (error) {}
            return master;
          },
          volume: function () { return master; },
          setFrameLimit: function (value) {
            var number = Math.round(Number(value));
            if (number >= 1) { limit = number; }
            return limit;
          },
          state: function () {
            var now = (root.performance && root.performance.now) ? root.performance.now() : 0;
            var recent = 0;
            for (var i = 0; i < ran.length; i += 1) { if (now - ran[i] <= 1000) { recent += 1; } }
            var levels = usable ? alive(elements).map(function (element) {
              var value = -1;
              try { value = native.get.call(element); } catch (error) {}
              return value;
            }) : [];
            return JSON.stringify({ volume: master, elements: levels.length, levels: levels, contexts: alive(contexts).length,
                                    frameLimit: limit, frames: recent, throttled: !!nativeRequest, elementVolume: usable });
          }
        }),
        enumerable: false, writable: false, configurable: false
      });
    })();
    """

    // MARK: Reaching the running page

    /// One thing the agent asks of a running page: a name from a fixed list and JSON values.
    /// It is carried out by `courier` in the monitor world, or by `pageOperations` in the page's
    /// own world, and answers with a string. See `WebCourier` for why no script text is ever
    /// evaluated in a wallpaper's page.
    struct Operation: @unchecked Sendable {
        enum World: String, Sendable {
            /// The script world the page cannot reach.
            case monitor
            /// The page's own world.
            case page
        }

        let world: World
        let name: String
        /// Numbers, strings, booleans and `NSNull`.
        let arguments: [Any]
        /// Set for an operation whose newest instance is the only one that matters: one that
        /// still waits to be handed over is replaced by it.
        var replaces: String?
        /// Nothing comes back: the courier does not pass the page's answer on (the audio
        /// values, 30 a second, need none).
        var quiet = false

        /// Answers "alive". A page whose process hangs answers nothing.
        static let alive = Operation(world: .monitor, name: "alive", arguments: [])

        /// What the monitor world counted: `{"total":n,"hosts":{},"guarded":bool,"navigations":n,"navigationHosts":{}}`.
        static let readBlocked = Operation(world: .monitor, name: "blocked", arguments: [])

        /// A `mousemove` event at a place of the page, dispatched to the element there so that
        /// it bubbles through `document` and `window` like a real one, with `movementX` and
        /// `movementY` from the place of the event before it. It is a synthetic event
        /// (`isTrusted` is false) and does not drive `:hover`. Answers "moved".
        static func pointerMove(x: Double, y: Double) -> Operation {
            Operation(world: .monitor, name: "move", arguments: [rounded(x), rounded(y)], replaces: "move")
        }

        /// The left mouse button at a place of the page, as the events a real button gives: a
        /// press is `mousedown` at the element there; its release is `mouseup` at the element
        /// under the pointer then, and `click` at the nearest element that holds both (as a
        /// browser does when the button comes up over another element than it went down on; no
        /// `click` at all when the element of the press has left the document meanwhile); a
        /// cancelled press is `mouseup` alone. Like `pointerMove` the events are synthetic
        /// (`isTrusted` is false): they reach the page's listeners, and `mousedown` and
        /// `mouseup` trigger nothing the browser does on a real press (no focus, no selection).
        /// A dispatched `click` does what `element.click()` does: the element's own activation
        /// runs (a checkbox toggles, a link is followed, and a navigation it starts is judged
        /// like any other of the page). None of them counts as a user gesture.
        ///
        /// The element of the press is remembered in the monitor world, where the page cannot
        /// reach it. Answers the phase and the tag of the element, and for a release that
        /// became a click a third word: "up DIV click".
        static func pointerButton(_ phase: PointerButtonPhase, x: Double, y: Double) -> Operation {
            Operation(world: .monitor, name: "button", arguments: [phase.rawValue, rounded(x), rounded(y)])
        }

        /// What the page offers and what it asked for:
        /// `{"visibility":"visible","applyUserProperties":bool,"applyGeneralProperties":bool,"setPaused":bool,"calls":{}}`.
        static let readPage = Operation(world: .page, name: "page", arguments: [])

        /// What the playback script holds the page to (`__driftglassPlayback.state()`), or `{}`.
        static let readPlayback = Operation(world: .page, name: "playback", arguments: [])

        /// Answers the volume in force, or "absent" when the playback script is not there.
        static func setPlaybackVolume(_ volume: Double) -> Operation {
            Operation(world: .page, name: "volume", arguments: [min(1, max(0, volume))])
        }

        /// Answers the limit in force, or "absent".
        static func setPlaybackFrameLimit(_ limit: Int) -> Operation {
            Operation(world: .page, name: "frameLimit", arguments: [max(1, limit)])
        }

        /// Calls the page's own listener. `user` and `general` are JSON texts or nil. The answer
        /// says what was really called: `{"listener":bool,"user":bool,"general":bool,"error":string|null}`.
        static func deliver(user: String?, general: String?) -> Operation {
            Operation(world: .page, name: "deliver", arguments: [user.map { $0 as Any } ?? NSNull(), general.map { $0 as Any } ?? NSNull()])
        }

        /// Calls every audio listener the page registered with a plain array of these 128
        /// numbers. Quiet; a value still waiting is replaced by a newer one.
        static func audio(_ values: [Float]) -> Operation {
            Operation(world: .page, name: "audio", arguments: [values.map { Double($0) }], replaces: "audio", quiet: true)
        }

        /// Round 2 of 1.0.0: the files of a preset's folder property, as addresses relative to
        /// the page. Answers "called", "kept" or "threw ...".
        /// `call`: the property hands the page all of its files (`"mode": "fetchall"`), so
        /// `userDirectoryFilesAddedOrChanged` is called; otherwise the list is only kept.
        static func directory(property: String, files: [String], call: Bool) -> Operation {
            let text = (try? JSONSerialization.data(withJSONObject: files)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            return Operation(world: .page, name: "directory", arguments: [property, text, call])
        }

        /// `{"listeners":n,"deliveries":n}`: the audio listeners of the page and how often they
        /// were called.
        static let readAudio = Operation(world: .page, name: "audioState", arguments: [])

        /// Calls `wallpaperPropertyListener.setPaused`, when the page defines it. Answers
        /// "called", "threw ..." or "absent".
        static func setPaused(_ paused: Bool) -> Operation {
            Operation(world: .page, name: "paused", arguments: [paused])
        }

        private static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }
    }

    /// The names the two scripts find each other by: made for one renderer, known to nobody else.
    static func courierToken() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    /// Injected into the main frame at document start, in the page's own world: the operations
    /// that need the page's own objects (its property listener, the playback script). They are
    /// reached over a `MessagePort` that the courier script hands over before any script of the
    /// page runs: the two scripts find each other with two events on `window` whose names carry
    /// `token`, whichever of them runs first, and both stop listening then. Nothing is put on
    /// `window`, and the page gets no way to call the agent.
    ///
    /// The functions here run in the page's world, where the page can replace what they use
    /// (`JSON`, array methods); what they answer is therefore only ever about the page itself.
    static func pageOperations(token: String) -> String {
        pageOperationsBody.replacingOccurrences(of: "__TOKEN__", with: token)
    }

    private static let pageOperationsBody = """
    (function (token) {
      'use strict';
      if (window.top !== window) { return; }
      var apply = Reflect.apply, text = String, send = MessagePort.prototype.postMessage;
      var operations = Object.create(null);
      operations.page = function () {
        var listener = window.wallpaperPropertyListener;
        var api = window.__driftglassWallpaperAPI;
        return JSON.stringify({
          visibility: document.visibilityState,
          applyUserProperties: !!listener && typeof listener.applyUserProperties === 'function',
          applyGeneralProperties: !!listener && typeof listener.applyGeneralProperties === 'function',
          setPaused: !!listener && typeof listener.setPaused === 'function',
          calls: api ? JSON.parse(api.calls()) : {},
          rewritten: window.__driftglassPresetAddresses ? window.__driftglassPresetAddresses.count() : 0,
          randomAnswers: api && typeof api.randomAnswers === 'function' ? api.randomAnswers() : 0
        });
      };
      // The files of a preset's folder property: kept for random-file requests, and handed to
      // `userDirectoryFilesAddedOrChanged` when the page defines it. Answers "called",
      // "kept" (no such callback) or "threw ...".
      operations.directory = function (property, filesText, call) {
        var files = JSON.parse(filesText);
        var api = window.__driftglassWallpaperAPI;
        if (api && typeof api.setDirectory === 'function') { api.setDirectory(property, files); }
        var listener = window.wallpaperPropertyListener;
        if (call && listener && typeof listener.userDirectoryFilesAddedOrChanged === 'function') {
          try { listener.userDirectoryFilesAddedOrChanged(property, files); return 'called'; } catch (error) { return 'threw ' + String(error); }
        }
        return 'kept';
      };
      operations.playback = function () {
        return window.__driftglassPlayback ? window.__driftglassPlayback.state() : '{}';
      };
      operations.volume = function (value) {
        return window.__driftglassPlayback ? String(window.__driftglassPlayback.setVolume(value)) : 'absent';
      };
      operations.frameLimit = function (value) {
        return window.__driftglassPlayback ? String(window.__driftglassPlayback.setFrameLimit(value)) : 'absent';
      };
      operations.deliver = function (userText, generalText) {
        var listener = window.wallpaperPropertyListener;
        var result = { listener: !!listener, user: false, general: false, error: null };
        if (!listener) { return JSON.stringify(result); }
        function note(error) { result.error = (result.error ? result.error + '; ' : '') + String(error); }
        if (userText !== null && typeof listener.applyUserProperties === 'function') {
          try { listener.applyUserProperties(JSON.parse(userText)); result.user = true; } catch (error) { note(error); }
        }
        if (generalText !== null && typeof listener.applyGeneralProperties === 'function') {
          try { listener.applyGeneralProperties(JSON.parse(generalText)); result.general = true; } catch (error) { note(error); }
        }
        return JSON.stringify(result);
      };
      operations.audio = function (values) {
        var api = window.__driftglassWallpaperAPI;
        return api ? text(api.audio(values)) : 'absent';
      };
      operations.audioState = function () {
        var api = window.__driftglassWallpaperAPI;
        return api ? api.audioState() : '{"listeners":0,"deliveries":0}';
      };
      operations.paused = function (paused) {
        var listener = window.wallpaperPropertyListener;
        if (listener && typeof listener.setPaused === 'function') {
          try { listener.setPaused(paused); return 'called'; } catch (error) { return 'threw ' + String(error); }
        }
        return 'absent';
      };
      var offer = 'driftglass-offer-' + token, ready = 'driftglass-ready-' + token;
      function take(event) {
        event.stopImmediatePropagation();
        window.removeEventListener(offer, take, true);
        var port = event.ports && event.ports[0];
        if (!port) { return; }
        port.onmessage = function (message) {
          var command = message.data, answer = { id: command.id };
          try {
            answer.value = text(apply(operations[command.op], null, command.args));
          } catch (error) {
            answer.error = text(error);
          }
          apply(send, port, [answer]);
        };
        // The courier hears once that the page has an audio listener (then the agent knows the
        // wallpaper reads sound). The page could say so itself; all it gains is the spectrum.
        var api = window.__driftglassWallpaperAPI, told = false;
        if (api && typeof api.watchAudio === 'function') {
          api.watchAudio(function () {
            if (told) { return; }
            told = true;
            apply(send, port, [{ event: 'audio-listener' }]);
          });
        }
      }
      window.addEventListener(offer, take, true);
      window.dispatchEvent(new Event(ready));
    })('__TOKEN__');
    """

    /// Injected into the main frame at document start, in the monitor world: asks the agent for
    /// work (`webkit.messageHandlers`, which exists in this world only), carries it out and
    /// answers. See `WebCourier`.
    ///
    /// Work for the page's own world goes over the port to `pageOperations`, and an answer from
    /// there is passed on only for work that was sent there, once: whatever the page does with
    /// its end of the port, it can answer nothing but questions about itself.
    static func courier(token: String) -> String {
        courierBody.replacingOccurrences(of: "__TOKEN__", with: token)
            .replacingOccurrences(of: "__HANDLER__", with: WebCourier.handlerName)
    }

    private static let courierBody = """
    (function (token) {
      'use strict';
      if (window.top !== window || globalThis.__driftglassCourier) { return; }
      var handlers = window.webkit && window.webkit.messageHandlers;
      var handler = handlers && handlers.__HANDLER__;
      if (!handler) { return; }
      globalThis.__driftglassCourier = true;
      function nothing() {}

      // The port to the page's own world.
      var channel = new MessageChannel(), relayed = Object.create(null);
      var offer = 'driftglass-offer-' + token, ready = 'driftglass-ready-' + token;
      function hand() { window.dispatchEvent(new MessageEvent(offer, { ports: [channel.port2] })); }
      function again() { window.removeEventListener(ready, again, true); hand(); }
      window.addEventListener(ready, again, true);
      hand();

      function report(id, value, error) {
        var message = { kind: 'done', id: id };
        if (typeof value === 'string') { message.value = value; } else { message.error = typeof error === 'string' ? error : 'no answer'; }
        try { handler.postMessage(message).then(nothing, nothing); } catch (failure) {}
      }
      channel.port1.onmessage = function (message) {
        var answer = message.data;
        if (answer && answer.event === 'audio-listener') {
          try { handler.postMessage({ kind: 'event', name: 'audio-listener' }).then(nothing, nothing); } catch (failure) {}
          return;
        }
        if (!answer || typeof answer.id !== 'number' || !relayed[answer.id]) { return; }
        delete relayed[answer.id];
        report(answer.id, answer.value, answer.error);
      };

      // The pointer.
      var last = null, pressed = null;
      function at(x, y) { return document.elementFromPoint(x, y) || document.documentElement || document; }
      function fire(type, node, x, y, more) {
        var fields = { bubbles: true, cancelable: true, composed: true, view: window, clientX: x, clientY: y, screenX: x, screenY: y };
        for (var name in more) { fields[name] = more[name]; }
        node.dispatchEvent(new MouseEvent(type, fields));
      }
      var operations = Object.create(null);
      operations.alive = function () { return 'alive'; };
      operations.blocked = function () {
        return globalThis.__driftglassBlocked ? globalThis.__driftglassBlocked()
          : '{"total":0,"hosts":{},"guarded":false,"navigations":0,"navigationHosts":{}}';
      };
      operations.move = function (x, y) {
        var dx = last ? x - last.x : 0, dy = last ? y - last.y : 0;
        last = { x: x, y: y };
        fire('mousemove', at(x, y), x, y, { movementX: dx, movementY: dy });
        return 'moved';
      };
      operations.button = function (phase, x, y) {
        var target = at(x, y), name = target.tagName || 'document';
        if (phase === 'down') {
          pressed = target;
          // The press is where the pointer is: the next position is a movement from here.
          last = { x: x, y: y };
          fire('mousedown', target, x, y, { button: 0, buttons: 1, detail: 1 });
          return 'down ' + name;
        }
        var from = pressed;
        pressed = null;
        fire('mouseup', target, x, y, { button: 0, buttons: 0, detail: 1 });
        if (phase === 'up' && from) {
          var node = target;
          while (node && node !== from && !(node.contains && node.contains(from))) { node = node.parentNode; }
          if (node) {
            fire('click', node, x, y, { button: 0, buttons: 0, detail: 1 });
            return 'up ' + name + ' click';
          }
        }
        return phase + ' ' + name;
      };

      function carryOut(command) {
        if (command.world === 'page') {
          // A quiet operation (the audio values) is answered by nobody: nothing comes back.
          if (!command.quiet) { relayed[command.id] = true; }
          channel.port1.postMessage({ id: command.id, op: command.op, args: command.args });
          return;
        }
        var value, error;
        try { value = String(operations[command.op].apply(null, command.args)); } catch (failure) { error = String(failure); }
        report(command.id, value, error);
      }
      // Asking for work. Each run of asking names itself: the agent serves the newest name
      // only and answers every other one "retired", which ends that run. (The document before
      // this one can still receive an answer after the page was loaded again; without the
      // names the two would take the work from each other in turn.) A document that comes
      // back from the page cache starts a new run.
      var turn = 0;
      function start() {
        turn += 1;
        var mine = turn, instance = Date.now() + '-' + Math.random().toString(36).slice(2);
        function poll() {
          var asked;
          try { asked = handler.postMessage({ kind: 'poll', instance: instance }); } catch (failure) { return; }
          asked.then(function (work) {
            if (mine !== turn || work === 'retired') { return; }
            for (var index = 0; work && index < work.length; index += 1) {
              try { carryOut(work[index]); } catch (failure) {}
            }
            poll();
          }, function () {
            // The agent refused or its renderer is going away; asked again a second later
            // for the case that it was neither.
            if (mine === turn) { setTimeout(function () { if (mine === turn) { poll(); } }, 1000); }
          });
        }
        poll();
      }
      window.addEventListener('pageshow', function (event) { if (event.persisted) { start(); } }, true);
      start();
    })('__TOKEN__');
    """

    /// A JavaScript string literal for `text`, or `null`.
    static func literal(_ text: String?) -> String {
        guard let text else { return "null" }
        guard let data = try? JSONSerialization.data(withJSONObject: [text], options: [.withoutEscapingSlashes]),
              var encoded = String(data: data, encoding: .utf8), encoded.count >= 2 else {
            return "null"
        }
        encoded.removeFirst()
        encoded.removeLast()
        // Legal inside JSON strings, line breaks inside older JavaScript string literals.
        return encoded.replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }
}
