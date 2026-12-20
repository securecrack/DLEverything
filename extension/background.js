'use strict';

/* DLEverything background page
 * - sniffs media requests per tab (webRequest)
 * - talks to the ytdl_native native host (yt-dlp)
 * - keeps download job state so progress survives the popup being closed
 */

const HOST = 'ytdl_native';

// Candidate media URLs we want to remember for a tab.
const MEDIA_RE = /\.(m3u8|mpd|mp4|webm|m4s|mov|mkv|flv|mp3|m4a|aac|ogg|opus|wav)(\?|#|$)/i;
const STREAM_HINTS = /(googlevideo\.com\/videoplayback|\.m3u8(\?|#|$)|\.mpd(\?|#|$)|manifest\.json|master\.json)/i;
const IGNORE_RE = /\.(jpe?g|png|gif|webp|svg|ico|css|js|woff2?|ttf)(\?|#|$)/i;

const MAX_PER_TAB = 25;
const mediaByTab = new Map();

function noteMedia(details) {
  const { tabId, url, type } = details;
  if (tabId == null || tabId < 0) return;

  // A top-level navigation starts a fresh page: drop what we sniffed before.
  if (type === 'main_frame') {
    mediaByTab.delete(tabId);
    return;
  }
  if (type !== 'media' && type !== 'xmlhttprequest' && type !== 'object' && type !== 'other') return;
  if (IGNORE_RE.test(url)) return;
  if (!MEDIA_RE.test(url) && !STREAM_HINTS.test(url)) return;

  let list = mediaByTab.get(tabId);
  if (!list) {
    list = [];
    mediaByTab.set(tabId, list);
  }
  if (list.some((x) => x.url === url)) return;

  list.unshift({
    url,
    type,
    time: Date.now(),
    pageUrl: details.originUrl || details.documentUrl || ''
  });
  if (list.length > MAX_PER_TAB) list.length = MAX_PER_TAB;
}

browser.webRequest.onBeforeRequest.addListener(
  noteMedia,
  { urls: ['<all_urls>'], types: ['media', 'xmlhttprequest', 'object', 'other', 'main_frame'] }
);

browser.tabs.onRemoved.addListener((tabId) => mediaByTab.delete(tabId));
browser.tabs.onUpdated.addListener((tabId, changeInfo) => {
  if (changeInfo.url) mediaByTab.delete(tabId);
});

/* ------------------------------------------------------------------ */
/* Native host / download job                                          */
/* ------------------------------------------------------------------ */

let job = null;      // { id, status, percent, speed, eta, filename, message, filepath, url }
let jobPort = null;  // active connectNative port

function timeout(ms) {
  return new Promise((_, reject) => setTimeout(() => reject(new Error('Helper did not respond')), ms));
}

function nativeSend(msg) {
  return browser.runtime.sendNativeMessage(HOST, msg);
}

function setJob(patch) {
  job = Object.assign({}, job || {}, patch);
}

function startDownload(msg) {
  if (job && (job.status === 'starting' || job.status === 'downloading')) {
    return { ok: false, error: 'A download is already running' };
  }

  const id = Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
  job = {
    id,
    status: 'starting',
    percent: 0,
    speed: null,
    eta: null,
    filename: null,
    message: 'Starting helper\u2026',
    url: msg.url,
    startedAt: Date.now()
  };

  let port;
  try {
    port = browser.runtime.connectNative(HOST);
  } catch (e) {
    setJob({ status: 'error', message: String((e && e.message) || e) });
    return { ok: false, error: String((e && e.message) || e) };
  }

  jobPort = port;
  let finished = false;

  port.onMessage.addListener((m) => {
    if (!m || !job || job.id !== id) return;
    switch (m.type) {
      case 'progress':
        setJob({
          status: 'downloading',
          percent: m.percent != null ? m.percent : job.percent,
          speed: m.speed != null ? m.speed : job.speed,
          eta: m.eta != null ? m.eta : job.eta,
          filename: m.filename || job.filename,
          message: 'Downloading\u2026'
        });
        break;
      case 'status':
        setJob({ message: m.msg || job.message });
        break;
      case 'done':
        finished = true;
        setJob({ status: 'done', percent: 100, filepath: m.filepath, message: 'Saved' });
        break;
      case 'error':
        finished = true;
        setJob({ status: 'error', message: m.message || 'Download failed' });
        break;
      default:
        break;
    }
  });

  port.onDisconnect.addListener((p) => {
    const err = p && p.error ? p.error.message : null;
    if (jobPort === port) jobPort = null;
    if (finished || !job || job.id !== id) return;
    if (job.status !== 'done' && job.status !== 'error') {
      setJob({ status: 'error', message: err || 'Helper closed unexpectedly' });
    }
  });

  port.postMessage({
    cmd: 'download',
    url: msg.url,
    referer: msg.referer || '',
    format: msg.format || 'best',
    name: msg.name || ''
  });

  return { ok: true, job };
}

/* ------------------------------------------------------------------ */
/* Message router                                                      */
/* ------------------------------------------------------------------ */

async function handleMessage(msg) {
  switch (msg.type) {
    case 'ping': {
      try {
        const p = await Promise.race([nativeSend({ cmd: 'ping' }), timeout(2500)]);
        return { ok: true, info: p };
      } catch (e) {
        return { ok: false, error: String((e && e.message) || e) };
      }
    }
    case 'sniffed':
      return { list: mediaByTab.get(msg.tabId) || [] };

    case 'probe': {
      try {
        const r = await Promise.race([
          nativeSend({ cmd: 'probe', url: msg.url, referer: msg.referer || '' }),
          timeout(60000)
        ]);
        return r || { ok: false, error: 'Empty response from helper' };
      } catch (e) {
        return { ok: false, error: String((e && e.message) || e) };
      }
    }
    case 'startDownload':
      return startDownload(msg);

    case 'getJob':
      return { job };

    case 'openRecorder':
      await browser.tabs.create({ url: browser.runtime.getURL('recorder.html') });
      return { ok: true };

    default:
      return { ok: false, error: 'Unknown message type' };
  }
}

browser.runtime.onMessage.addListener((msg) => {
  return handleMessage(msg).catch((e) => ({ ok: false, error: String((e && e.message) || e) }));
});
