'use strict';

const startBtn = document.getElementById('start');
const stopBtn = document.getElementById('stop');
const statusEl = document.getElementById('status');
const preview = document.getElementById('preview');

let stream = null;
let recorder = null;
let chunks = [];

function pickMime() {
  const types = [
    'video/webm;codecs=vp9,opus',
    'video/webm;codecs=vp8,opus',
    'video/webm'
  ];
  for (const t of types) {
    if (window.MediaRecorder && MediaRecorder.isTypeSupported(t)) return t;
  }
  return '';
}

async function start() {
  chunks = [];
  statusEl.textContent = 'Waiting for you to pick a tab\u2026';

  let s;
  try {
    s = await navigator.mediaDevices.getDisplayMedia({
      video: { frameRate: 30 },
      audio: true
    });
  } catch (e) {
    statusEl.textContent = 'Recording cancelled.';
    return;
  }

  stream = s;
  preview.srcObject = stream;
  preview.style.display = 'block';
  preview.play().catch(() => {});

  const mime = pickMime();
  try {
    recorder = mime ? new MediaRecorder(stream, { mimeType: mime, videoBitsPerSecond: 8000000 })
                    : new MediaRecorder(stream);
  } catch (e) {
    statusEl.textContent = 'Could not start the recorder: ' + ((e && e.message) || e);
    stream.getTracks().forEach((t) => t.stop());
    return;
  }

  recorder.ondataavailable = (ev) => {
    if (ev.data && ev.data.size) chunks.push(ev.data);
  };

  recorder.onstop = () => {
    const blob = new Blob(chunks, { type: 'video/webm' });
    chunks = [];
    const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = 'DLEverything-recording-' + stamp + '.webm';
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 60000);
    statusEl.textContent = 'Saved to your Downloads folder (' + (blob.size / 1048576).toFixed(1) + ' MB).';
  };

  // If the user clicks the browser's own "Stop sharing" button, finish cleanly too.
  stream.getVideoTracks()[0].addEventListener('ended', () => {
    if (recorder && recorder.state !== 'inactive') recorder.stop();
  });

  recorder.start(1000);
  startBtn.disabled = true;
  stopBtn.disabled = false;
  statusEl.textContent = 'Recording\u2026 play the video now. Click "Stop & save" when done.';
}

function stop() {
  if (recorder && recorder.state !== 'inactive') recorder.stop();
  if (stream) stream.getTracks().forEach((t) => t.stop());
  startBtn.disabled = false;
  stopBtn.disabled = true;
}

startBtn.addEventListener('click', start);
stopBtn.addEventListener('click', stop);
