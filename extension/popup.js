'use strict';

const $ = (id) => document.getElementById(id);

let currentTab = null;
let currentJob = null;

function el(tag, cls, text) {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text !== undefined) e.textContent = text;
  return e;
}

function shortHost(u) {
  try {
    const x = new URL(u);
    const p = x.pathname.length > 34 ? x.pathname.slice(0, 34) + '\u2026' : x.pathname;
    return x.hostname + p;
  } catch (e) {
    return String(u).slice(0, 60);
  }
}

/* Turn a browser tab title into the human name of the media on the page.
 * Reddit tabs look like "Post title : r/Subreddit"; strip that suffix so the
 * list and the saved file are named after the post itself. */
function cleanTitle(raw) {
  let t = String(raw || '').trim();
  if (!t) return '';
  t = t.replace(/\s+[:\-\u2013\u2014|]\s+r\/[A-Za-z0-9_]+\s*$/i, '');
  t = t.replace(/\s+[-\u2013\u2014|]\s*(YouTube|Reddit|Twitter|X|Instagram|TikTok|Facebook|Vimeo)\s*$/i, '');
  return t.trim();
}

const WIDTH_TO_QUALITY = {
  256: '144p', 426: '240p', 640: '360p', 854: '480p', 960: '540p',
  1280: '720p', 1920: '1080p', 2560: '1440p', 3840: '2160p'
};

/* Pull a short quality hint out of a raw media URL, e.g.
 *   .../m2-res_1280p.mp4      -> 720p
 *   .../DASH_720.mp4          -> 720p
 *   .../DASH_audio.mp4        -> audio only
 * Returns '' when the URL has no useful hint. */
function streamQuality(url) {
  const u = String(url || '');
  let m = u.match(/res[_-](\d{2,4})p/i);
  if (m) {
    // Reddit's packaged-media URLs use the frame width (res_1280p -> 1280x720).
    const n = Number(m[1]);
    return WIDTH_TO_QUALITY[n] || (n + 'w');
  }
  m = u.match(/\/(\d{3,4})p[\/._-]/i);
  if (m) return m[1] + 'p';
  m = u.match(/(?:CMAF|DASH|HLS|VIDEO)[_-]?(\d{3,4})p?/i);
  if (m) return m[1] + 'p';
  if (/(DASH_audio|audio[_-]?only|\.m4a(\?|#|$)|\.mp3(\?|#|$)|\.aac(\?|#|$)|\.opus(\?|#|$)|\.ogg(\?|#|$))/i.test(u)) {
    return 'audio only';
  }
  return '';
}

function fmtDuration(s) {
  const n = Math.round(Number(s));
  if (!isFinite(n) || n <= 0) return '';
  const h = Math.floor(n / 3600);
  const m = Math.floor((n % 3600) / 60);
  const sec = n % 60;
  const mm = h ? String(m).padStart(2, '0') : String(m);
  return (h ? h + ':' : '') + mm + ':' + String(sec).padStart(2, '0');
}

function fmtSpeed(bps) {
  if (!bps) return '';
  if (bps >= 1048576) return (bps / 1048576).toFixed(1) + ' MB/s';
  if (bps >= 1024) return Math.round(bps / 1024) + ' KB/s';
  return Math.round(bps) + ' B/s';
}

async function init() {
  try {
    const tabs = await browser.tabs.query({ active: true, currentWindow: true });
    currentTab = tabs[0] || null;
    $('tabinfo').textContent = currentTab ? (currentTab.title || currentTab.url || '') : 'No active tab';
    $('tabinfo').title = currentTab ? (currentTab.url || '') : '';
  } catch (e) {
    currentTab = null;
  }

  let helperOk = false;
  try {
    const p = await browser.runtime.sendMessage({ type: 'ping' });
    helperOk = !!(p && p.ok);
  } catch (e) {
    helperOk = false;
  }
  if (!helperOk) $('helper-warn').classList.remove('hidden');

  window.__sniffed = [];
  window.__showSniffed = false;

  if (currentTab) await refreshSniffed(currentTab.id);

  if (!helperOk) {
    $('probe-status').textContent = 'Install the helper to use yt-dlp downloads.';
  } else if (currentTab && /^https?:/i.test(currentTab.url || '')) {
    probe(currentTab);
  } else {
    $('probe-status').textContent = 'This tab is not a http(s) page.';
  }

  pollJob();
  setInterval(pollJob, 500);

  $('record-btn').addEventListener('click', () => {
    browser.runtime.sendMessage({ type: 'openRecorder' }).catch(() => {});
  });
}

async function refreshSniffed(tabId) {
  let res;
  try {
    res = await browser.runtime.sendMessage({ type: 'sniffed', tabId });
  } catch (e) {
    return;
  }
  window.__sniffed = (res && res.list) || [];
  if (window.__showSniffed) renderSniffed(window.__sniffed);
}

function renderSniffed(list) {
  const ul = $('sniff-list');
  ul.textContent = '';
  if (!list.length) {
    $('sniff-section').classList.add('hidden');
    return;
  }
  // Use the page/post title as the name instead of the raw stream URL, so a
  // Reddit post with several video/audio streams still reads like the post
  // the user is looking at. Each entry gets a quality hint and a #n suffix
  // when two streams would otherwise have the same name.
  const pageTitle = currentTab ? cleanTitle(currentTab.title) : '';
  const counts = {};
  list.slice(0, 12).forEach((item) => {
    const q = streamQuality(item.url);
    const base = pageTitle || shortHost(item.url);
    const key = base + '|' + q;
    const seen = counts[key] || 0;
    counts[key] = seen + 1;
    const label = base + (q ? '  \u00b7  ' + q : '') + (seen ? '  #' + (seen + 1) : '');

    const li = el('li');
    const name = el('span', 'sniff-name', label);
    name.title = (pageTitle ? pageTitle + '\n' : '') + item.url;
    const btn = el('button', 'chip', 'Download');
    btn.addEventListener('click', () => {
      const downloadName = pageTitle || 'video';
      startDownload(item.url, 'best', currentTab ? currentTab.url : item.pageUrl, downloadName);
    });
    li.append(name, btn);
    ul.append(li);
  });
  $('sniff-section').classList.remove('hidden');
}

async function probe(tab) {
  $('probe-status').textContent = 'Looking up this page with yt-dlp\u2026';
  let res;
  try {
    res = await browser.runtime.sendMessage({ type: 'probe', url: tab.url, referer: tab.url });
  } catch (e) {
    res = { ok: false, error: String((e && e.message) || e) };
  }

  if (!res || !res.ok) {
    const found = window.__sniffed || [];
    $('probe-status').textContent = found.length
      ? 'yt-dlp could not read this page directly \u2014 using the media it loaded:'
      : 'yt-dlp could not recognise this page.';
    if (res && res.error) {
      const pe = $('probe-error');
      pe.textContent = res.error;
      pe.title = res.error;
      pe.classList.remove('hidden');
    }
    window.__showSniffed = true;
    renderSniffed(window.__sniffed || []);
    return;
  }

  $('probe-status').classList.add('hidden');
  const card = $('video-card');
  card.classList.remove('hidden');
  $('video-title').textContent = res.title || tab.url;

  const bits = [];
  if (res.uploader) bits.push(res.uploader);
  if (res.duration) bits.push(fmtDuration(res.duration));
  if (res.height) bits.push('max ' + res.height + 'p');
  $('video-meta').textContent = bits.join(' \u00b7 ');

  const row = $('quality-row');
  row.textContent = '';
  const maxH = Number(res.height) || 0;
  const heights = maxH ? [2160, 1440, 1080, 720, 480].filter((h) => h <= maxH) : [];

  const options = [{ label: 'Best', fmt: 'best', primary: true }]
    .concat(heights.map((h) => ({ label: h + 'p', fmt: String(h) })))
    .concat([{ label: 'Audio only', fmt: 'audio' }]);

  options.forEach((o) => {
    const b = el('button', 'chip' + (o.primary ? ' primary' : ''), o.label);
    b.addEventListener('click', () => startDownload(tab.url, o.fmt, tab.url));
    row.append(b);
  });
}

async function startDownload(url, format, referer, name) {
  let res;
  try {
    res = await browser.runtime.sendMessage({ type: 'startDownload', url, format, referer, name: name || '' });
  } catch (e) {
    res = { ok: false, error: String((e && e.message) || e) };
  }
  if (!res || !res.ok) {
    $('job-section').classList.remove('hidden');
    $('job-label').textContent = 'Could not start';
    $('job-percent').textContent = '';
    $('job-bar').style.width = '0%';
    $('job-bar').classList.remove('done');
    $('job-msg').textContent = (res && res.error) || 'Unknown error';
    return;
  }
  pollJob();
}

async function pollJob() {
  let res;
  try {
    res = await browser.runtime.sendMessage({ type: 'getJob' });
  } catch (e) {
    return;
  }
  const job = res && res.job;
  if (!job) return;
  const sig = job.id + '|' + job.status + '|' + job.percent + '|' + job.message + '|' + job.filename + '|' + job.speed;
  if (currentJob && currentJob.__sig === sig) return;
  job.__sig = sig;
  currentJob = job;
  renderJob(job);
}

function renderJob(job) {
  $('job-section').classList.remove('hidden');
  const bar = $('job-bar');
  const pct = Math.max(0, Math.min(100, Number(job.percent) || 0));
  bar.style.width = pct + '%';

  if (job.status === 'done') {
    $('job-label').textContent = 'Done';
    $('job-percent').textContent = '100%';
    bar.classList.add('done');
    $('job-msg').textContent = job.filepath || 'Saved';
  } else if (job.status === 'error') {
    $('job-label').textContent = 'Failed';
    $('job-percent').textContent = '';
    bar.classList.remove('done');
    $('job-msg').textContent = job.message || 'Download failed';
  } else {
    $('job-label').textContent = job.status === 'downloading' ? 'Downloading\u2026' : 'Starting\u2026';
    $('job-percent').textContent = job.percent != null ? Math.round(pct) + '%' : '';
    bar.classList.remove('done');
    const bits = [];
    if (job.filename) bits.push(job.filename);
    if (job.speed) bits.push(fmtSpeed(job.speed));
    $('job-msg').textContent = bits.join('  \u00b7  ') || job.message || '';
  }
}

document.addEventListener('DOMContentLoaded', init);
