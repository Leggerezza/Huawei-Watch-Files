/*
 * Encrypted web client (protocol v2).
 *
 * Uses the bundled @noble/ciphers + @noble/hashes build served at /enc.js -
 * never crypto.subtle, which does not exist on an http origin.
 *
 * The access code lives only in this closure. It is not written to
 * localStorage/sessionStorage, never put in the URL, and never sent over the
 * wire: the handshake proves knowledge of it by authenticating the first frame.
 */
(function () {
  'use strict';

  var N = window.NobleCrypto;
  var state = {
    sid: null, kReq: null, kRes: null,
    seq: 0, lastReply: 0,
    chunk: 262144,
    dir: '/',
    busy: false,
    queue: Promise.resolve(),
    cancelled: false,
    navAt: 0
  };

  function b64(bytes) {
    var s = '', u = new Uint8Array(bytes);
    for (var i = 0; i < u.length; i++) { s += String.fromCharCode(u[i]); }
    return btoa(s);
  }
  function unb64(text) {
    var bin = atob(text), u = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) { u[i] = bin.charCodeAt(i); }
    return u;
  }
  function cat(parts) {
    var len = 0, i;
    for (i = 0; i < parts.length; i++) { len += parts[i].length; }
    var out = new Uint8Array(len), off = 0;
    for (i = 0; i < parts.length; i++) { out.set(parts[i], off); off += parts[i].length; }
    return out;
  }
  function say(text, isError) {
    var el = document.getElementById('status');
    if (!el) { return; }
    el.textContent = text || '';
    el.className = isError ? 'err' : 'muted';
  }
  function reset() {
    state.sid = null; state.kReq = null; state.kRes = null;
    state.seq = 0; state.lastReply = 0;
  }

  /** One frame, serialised: a single promise chain keeps seq strictly increasing. */
  function frame(command) {
    var run = function () {
      return new Promise(function (resolve, reject) {
        var nonce = new Uint8Array(12);
        crypto.getRandomValues(nonce);
        var plain = new TextEncoder().encode(JSON.stringify(command));
        var ct;
        try {
          ct = N.gcm(state.kReq, nonce).encrypt(plain);
        } catch (e) { reject(e); return; }
        state.seq += 1;
        var body = JSON.stringify({ sid: state.sid, seq: state.seq, n: b64(nonce), ct: b64(ct) });
        // The watch drops idle connections, so a request can die in flight.
        // One silent retry covers that without bothering the user.
        function post(attempt) {
          return fetch('/enc/req', { method: 'POST', body: body, headers: { 'Content-Type': 'application/json' } })
            .catch(function (err) {
              if (attempt > 0) {
                return new Promise(function (res) { setTimeout(res, 350); })
                  .then(function () { return post(attempt - 1); });
              }
              throw err;
            });
        }
        post(1)
          .then(function (resp) {
            if (!resp.ok) {
              return resp.text().then(function (t) { throw new Error(resp.status + ' ' + t); });
            }
            return resp.json();
          })
          .then(function (env) {
            if (typeof env.seq !== 'number' || env.seq <= state.lastReply) {
              throw new Error('reply sequence out of order');
            }
            state.lastReply = env.seq;
            var out = N.gcm(state.kRes, unb64(env.n)).decrypt(unb64(env.ct));
            resolve(JSON.parse(new TextDecoder().decode(out)));
          })
          .catch(reject);
      });
    };
    var next = state.queue.then(run, run);
    state.queue = next.catch(function () {});
    return next;
  }

  function fail(e) {
    var msg = String(e && e.message ? e.message : e);
    if (msg.indexOf('Failed to fetch') >= 0 || msg.indexOf('NetworkError') >= 0) {
      say('与手表的连接中断了。请确认手表在线、同一 Wi-Fi，然后刷新页面并重新输入接入码。', true);
      state.busy = false;
      return;
    }
    if (msg.indexOf('400') === 0 || msg.indexOf('401') === 0) {
      reset();
      say('会话已过期或被拒绝，请重新输入接入码', true);
      document.getElementById('encui').style.display = 'none';
      document.getElementById('gate').style.display = '';
    } else {
      say('失败：' + msg, true);
    }
    state.busy = false;
  }

  function hello(code) {
    return fetch('/enc/hello').then(function (r) { return r.json(); }).then(function (h) {
      var salt = unb64(h.salt);
      var master = N.pbkdf2(N.sha256, code, salt, { c: h.iter, dkLen: 32 });
      var enc = new TextEncoder();
      state.kReq = N.hkdf(N.sha256, master, new Uint8Array(0), enc.encode('watch-files/req/v2'), 32);
      state.kRes = N.hkdf(N.sha256, master, new Uint8Array(0), enc.encode('watch-files/res/v2'), 32);
      state.sid = h.sid;
      state.chunk = h.chunk || 262144;
      state.seq = 0;
      state.lastReply = 0;
    });
  }

  function render(list) {
    var box = document.getElementById('entries');
    box.innerHTML = '';
    if (state.dir !== '/') {
      var up = document.createElement('div');
      up.className = 'entry up';
      up.innerHTML = '<span class="ico">↰</span><span class="name">上一级</span><span class="meta"></span><span class="acts"></span>';
      up.onclick = function () {
        var parts = state.dir.replace(/\/$/, '').split('/');
        parts.pop();
        state.dir = parts.join('/') || '/';
        load();
      };
      box.appendChild(up);
    }
    (list.entries || []).forEach(function (e) {
      var row = document.createElement('div');
      row.className = 'entry';
      var ico = document.createElement('span');
      ico.className = 'ico';
      ico.textContent = e.dir ? '📁' : '📄';
      row.appendChild(ico);
      var name = document.createElement('span');
      name.className = 'name';
      name.textContent = e.name;
      row.appendChild(name);
      var meta = document.createElement('span');
      meta.className = 'meta';
      meta.textContent = e.dir ? '目录' : (e.size >= 1024 * 1024
        ? (Math.round(e.size / 1024 / 1024 * 10) / 10 + ' MB')
        : (Math.round(e.size / 1024) + ' KB'));
      row.appendChild(meta);
      var acts = document.createElement('span');
      acts.className = 'acts';
      row.appendChild(acts);
      if (e.dir) {
        row.onclick = function () {
          // A double click must not descend twice into the same folder: it used
          // to turn /Audio into /Audio/Audio and every later click 404'd.
          var now = Date.now();
          if (now - state.navAt < 600) { return; }
          state.navAt = now;
          var target = (state.dir === '/' ? '' : state.dir) + '/' + e.name;
          if (target === state.dir) { return; }
          state.dir = target;
          load();
        };
      } else {
        row.onclick = function () {
          var now = Date.now();
          if (now - state.navAt < 600) { return; }
          state.navAt = now;
          download(e.name);
        };
      }
      var del = document.createElement('button');
      del.textContent = '删';
      del.className = 'ghost';
      del.onclick = function (ev) {
        ev.stopPropagation();
        if (!confirm('删除 ' + e.name + ' ?')) { return; }
        frame({ op: 'delete', p: (state.dir === '/' ? '' : state.dir) + '/' + e.name })
          .then(function (r) { say(r.ok ? '已删除' : r.error, !r.ok); load(); })
          .catch(fail);
      };
      var ren = document.createElement('button');
      ren.textContent = '改';
      ren.className = 'ghost';
      ren.onclick = function (ev) {
        ev.stopPropagation();
        var next = prompt('新名称', e.name);
        if (!next) { return; }
        frame({ op: 'rename', p: (state.dir === '/' ? '' : state.dir) + '/' + e.name, name: next })
          .then(function (r) { say(r.ok ? '已重命名' : r.error, !r.ok); load(); })
          .catch(fail);
      };
      acts.appendChild(ren);
      acts.appendChild(del);
      box.appendChild(row);
    });
    document.getElementById('path').textContent = state.dir;
  }

  function load() {
    if (state.busy) { return; }
    state.busy = true;
    say('读取中…');
    frame({ op: 'list', p: state.dir })
      .then(function (r) {
        state.busy = false;
        if (!r.ok) { say(r.error + '（路径 ' + state.dir + '）', true); return; }
        render(r);
        say('');
      })
      .catch(fail);
  }

  /** Downloads in 256 KB chunks, decrypting each and assembling a Blob. */
  function download(name) {
    var path = (state.dir === '/' ? '' : state.dir) + '/' + name;
    var parts = [], off = 0, total = 0;
    state.cancelled = false;
    say('下载 ' + name + ' …');
    function step() {
      if (state.cancelled) { say('已取消', true); return; }
      return frame({ op: 'get', p: path, off: off, len: state.chunk }).then(function (r) {
        if (!r.ok) { throw new Error(r.error || '读取失败'); }
        total = r.total;
        var piece = unb64(r.data);
        if (piece.length) { parts.push(piece); off += piece.length; }
        say('下载 ' + name + ' ' + Math.round(off * 100 / Math.max(1, total)) + '%');
        if (!r.eof) { return step(); }
        var blob = new Blob(parts, { type: 'application/octet-stream' });
        var a = document.createElement('a');
        a.href = URL.createObjectURL(blob);
        a.download = name;
        a.click();
        setTimeout(function () { URL.revokeObjectURL(a.href); }, 5000);
        say('已下载 ' + name + '（' + off + ' 字节）');
      });
    }
    step().catch(function (e) { say('下载失败：' + e.message, true); });
  }

  /** Uploads in 64 KB chunks so a large file never sits in watch memory. */
  function upload(file) {
    var chunk = 65536, off = 0, name = file.name;
    state.cancelled = false;
    say('上传 ' + name + ' …');
    function step() {
      if (state.cancelled) { say('已取消', true); return; }
      var slice = file.slice(off, Math.min(off + chunk, file.size));
      return slice.arrayBuffer().then(function (buf) {
        var last = off + buf.byteLength >= file.size;
        return frame({
          op: 'put', p: state.dir, name: name, off: off,
          data: b64(new Uint8Array(buf)), last: last
        }).then(function (r) {
          if (!r.ok) { throw new Error(r.error || '写入失败'); }
          off += buf.byteLength;
          say('上传 ' + name + ' ' + Math.round(off * 100 / Math.max(1, file.size)) + '%');
          if (!last) { return step(); }
          say('已上传 ' + name + '（' + off + ' 字节）');
          load();
        });
      });
    }
    return step().catch(function (e) { say('上传失败：' + e.message, true); });
  }

  function start(code) {
    reset();
    var go = document.getElementById('go');
    if (go) { go.disabled = true; }
    say('正在连接…（密钥派生约 1 秒）');
    hello(code).then(function () {
      return frame({ op: 'ping' });
    }).then(function (r) {
      if (!r.ok) { throw new Error('认证失败'); }
      document.getElementById('gate').style.display = 'none';
      document.getElementById('encui').style.display = '';
      say('加密会话已建立');
      load();
    }).catch(function (e) {
      reset();
      if (go) { go.disabled = false; }
      say('连接失败：' + (e && e.message ? e.message : '无法到达手表，请确认地址和端口'), true);
    });
  }

  document.addEventListener('DOMContentLoaded', function () {
    var codeInput = document.getElementById('code');
    if (codeInput) {
      // Focus the only field on the page and let Enter submit it: a form-less
      // input swallows Enter and the user just sees nothing happen.
      codeInput.focus();
      // The code is 8 hex characters. An IME cannot be forced to latin from the
      // page, so anything else typed is dropped as it arrives.
      codeInput.addEventListener('input', function () {
        var clean = codeInput.value.replace(/[^0-9a-fA-F]/g, '').toLowerCase().slice(0, 8);
        if (clean !== codeInput.value) { codeInput.value = clean; }
      });
      codeInput.addEventListener('keydown', function (ev) {
        if (ev.key === 'Enter') {
          ev.preventDefault();
          document.getElementById('go').click();
        }
      });
    }
    document.getElementById('go').onclick = function () {
      var code = document.getElementById('code').value.trim();
      if (code.length !== 8) { say('接入码是 8 位十六进制字符', true); return; }
      document.getElementById('code').value = '';
      start(code);
    };
    // --- drag and drop: drop files anywhere on the page to upload them here ---
    var drop = document.getElementById('drop');
    var dragDepth = 0;
    window.addEventListener('dragenter', function (ev) {
      ev.preventDefault();
      dragDepth += 1;
      if (drop && state.sid) { drop.classList.add('on'); }
    });
    window.addEventListener('dragover', function (ev) {
      ev.preventDefault();
    });
    window.addEventListener('dragleave', function (ev) {
      ev.preventDefault();
      dragDepth = Math.max(0, dragDepth - 1);
      if (dragDepth === 0 && drop) { drop.classList.remove('on'); }
    });
    window.addEventListener('drop', function (ev) {
      ev.preventDefault();
      dragDepth = 0;
      if (drop) { drop.classList.remove('on'); }
      if (!state.sid) { say('请先输入接入码连接，再拖入文件', true); return; }
      var files = ev.dataTransfer && ev.dataTransfer.files;
      if (!files || !files.length) { return; }
      var chain = Promise.resolve();
      for (var i = 0; i < files.length; i++) {
        (function (f) {
          chain = chain.then(function () { return upload(f); });
        })(files[i]);
      }
      chain.then(function () { load(); });
    });    document.getElementById('pick').onclick = function () {
      document.getElementById('file').click();
    };
    document.getElementById('file').onchange = function (ev) {
      var files = ev.target.files;
      if (!files || !files.length) { return; }
      var chain = Promise.resolve();
      for (var i = 0; i < files.length; i++) {
        (function (f) {
          chain = chain.then(function () { return upload(f); });
        })(files[i]);
      }
      chain.then(function () { ev.target.value = ''; });
    };
    document.getElementById('mkdir').onclick = function () {
      var name = prompt('新文件夹名称');
      if (!name) { return; }
      frame({ op: 'mkdir', p: state.dir, name: name })
        .then(function (r) { say(r.ok ? '已创建' : r.error, !r.ok); load(); })
        .catch(fail);
    };
    document.getElementById('cancel').onclick = function () {
      state.cancelled = true;
      say('已取消当前传输', true);
    };
  });
})();









