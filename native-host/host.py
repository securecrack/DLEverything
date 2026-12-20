#!/usr/bin/env python3
"""DLEverything native messaging host.

Speaks the Firefox/Chrome native messaging protocol:
    4-byte little-endian length + UTF-8 JSON, on stdin/stdout.

Uses yt-dlp as the download engine. One message per invocation, except
"download" which keeps the connection open and streams progress back.

Commands:
  {"cmd": "ping"}                       -> {"ok": true, "version": "..."}
  {"cmd": "probe", "url": "..."}        -> {"ok": true, "title": ..., "uploader": ...,
                                            "duration": ..., "height": ..., "ext": ...}
                                           or {"ok": false, "error": "..."}
  {"cmd": "download", "url": "...", "format": "best|2160|1440|1080|720|480|audio",
   "referer": "..."}                    -> streams {"type": "progress", ...},
                                            {"type": "status", ...},
                                            then {"type": "done", "filepath": "..."}
                                            or   {"type": "error", "message": "..."}
"""

import json
import os
import re
import struct
import sys
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
LOG_FILE = os.path.join(HERE, "host-error.log")
VERSION = "1.0.0"

# yt-dlp format selectors. "bv*+ba/b" is yt-dlp's default (best video + audio).
SELECTORS = {
    "best": "bv*+ba/b",
    "2160": "bv*[height<=2160]+ba/b[height<=2160]/bv*+ba/b",
    "1440": "bv*[height<=1440]+ba/b[height<=1440]/bv*+ba/b",
    "1080": "bv*[height<=1080]+ba/b[height<=1080]/bv*+ba/b",
    "720": "bv*[height<=720]+ba/b[height<=720]/bv*+ba/b",
    "480": "bv*[height<=480]+ba/b[height<=480]/bv*+ba/b",
    "audio": "ba/b",
}

COOKIES_FROM_BROWSER = ("firefox",)


def log(msg):
    try:
        with open(LOG_FILE, "a", encoding="utf-8") as fh:
            fh.write(time.strftime("[%Y-%m-%d %H:%M:%S] ") + str(msg) + "\n")
    except Exception:
        pass


# Windows needs the stdio pipes in binary mode for the length-prefixed protocol.
if os.name == "nt":
    import msvcrt

    msvcrt.setmode(sys.stdin.fileno(), os.O_BINARY)
    msvcrt.setmode(sys.stdout.fileno(), os.O_BINARY)


def read_msg():
    raw = sys.stdin.buffer.read(4)
    if len(raw) < 4:
        return None
    (length,) = struct.unpack("<I", raw)
    data = sys.stdin.buffer.read(length)
    if len(data) < length:
        return None
    return json.loads(data.decode("utf-8"))


def send(msg):
    data = json.dumps(msg, ensure_ascii=False).encode("utf-8")
    sys.stdout.buffer.write(struct.pack("<I", len(data)) + data)
    sys.stdout.buffer.flush()


def downloads_dir():
    """Return the user's real Downloads folder (works with redirected/localized folders)."""
    if os.name == "nt":
        try:
            import ctypes
            from ctypes import wintypes

            class GUID(ctypes.Structure):
                _fields_ = [
                    ("Data1", wintypes.DWORD),
                    ("Data2", wintypes.WORD),
                    ("Data3", wintypes.WORD),
                    ("Data4", ctypes.c_ubyte * 8),
                ]

            # FOLDERID_Downloads = {374DE290-123F-4565-9164-39C4925E467B}
            folder_id = GUID(
                0x374DE290,
                0x123F,
                0x4565,
                (ctypes.c_ubyte * 8)(0x91, 0x64, 0x39, 0xC4, 0x92, 0x5E, 0x46, 0x7B),
            )
            path_ptr = ctypes.c_void_p()
            hr = ctypes.windll.shell32.SHGetKnownFolderPath(
                ctypes.byref(folder_id), 0, None, ctypes.byref(path_ptr)
            )
            if hr == 0 and path_ptr.value:
                path = ctypes.wstring_at(path_ptr.value)
                ctypes.windll.ole32.CoTaskMemFree(path_ptr)
                if path and os.path.isdir(path):
                    return path
        except Exception:
            pass
    fallback = os.path.join(os.path.expanduser("~"), "Downloads")
    return fallback if os.path.isdir(fallback) else os.path.expanduser("~")


def first_entry(info):
    if info and info.get("_type") == "playlist" and info.get("entries"):
        for entry in info["entries"]:
            if entry:
                return entry
    return info


def playable_formats(info):
    """Real media formats only (drops storyboards / images)."""
    out = []
    for f in info.get("formats") or []:
        if f.get("ext") == "mhtml":
            continue
        if f.get("vcodec") == "none" and f.get("acodec") == "none":
            continue
        out.append(f)
    return out


def safe_filename(name, max_len=80):
    """Make a string safe as a Windows/macOS/Linux file name (without extension)."""
    name = re.sub(r'[<>:"/\\|?*\x00-\x1f]', " ", str(name))
    name = re.sub(r"\s+", " ", name).strip(" .")
    return name[:max_len] or "download"


def ffmpeg_location():
    """Bundled ffmpeg (friend installer puts it in DLEverything\\bin)."""
    for folder in (
        os.path.join(HERE, "bin"),
        os.path.join(os.path.dirname(HERE), "bin"),
    ):
        if os.path.isfile(os.path.join(folder, "ffmpeg.exe")) or os.path.isfile(
            os.path.join(folder, "ffmpeg")
        ):
            return folder
    return None


def ytdlp_base_opts():
    opts = {
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        "noplaylist": True,
        "socket_timeout": 25,
    }
    ff = ffmpeg_location()
    if ff:
        opts["ffmpeg_location"] = ff
    return opts


def cmd_probe(msg):
    try:
        import yt_dlp
    except Exception as exc:
        send({"ok": False, "error": "yt-dlp is not installed for this helper (%s). Run install_windows.cmd again." % exc})
        return

    url = msg.get("url") or ""
    if not url:
        send({"ok": False, "error": "No URL given"})
        return

    def attempt(with_cookies):
        opts = ytdlp_base_opts()
        opts["skip_download"] = True
        if with_cookies:
            opts["cookiesfrombrowser"] = COOKIES_FROM_BROWSER
        with yt_dlp.YoutubeDL(opts) as ydl:
            info = first_entry(ydl.extract_info(url, download=False)) or {}
        formats = playable_formats(info)
        if not formats:
            raise RuntimeError("No playable video/audio formats found")
        return info, formats

    # Try with cookies first (for logged-in pages), then fall back to no
    # cookies. Some sites (notably YouTube in 2026) serve the signed-in client
    # only storyboards; the anonymous client returns the real formats.
    errors = []
    info, formats = None, []
    for with_cookies in (True, False):
        try:
            info, formats = attempt(with_cookies)
            break
        except Exception as exc:
            errors.append(str(exc)[:300])
            log("probe attempt failed for %s (%s): %r" % (
                url, "cookies" if with_cookies else "no cookies", exc))

    if info is None:
        send({"ok": False, "error": " | ".join(errors)[:600]})
        return

    heights = sorted({int(f["height"]) for f in formats if f.get("height")}, reverse=True)
    send(
        {
            "title": info.get("title") or url,
            "ok": True,
            "uploader": info.get("uploader") or info.get("channel") or "",
            "duration": info.get("duration"),
            "height": heights[0] if heights else info.get("height"),
            "ext": info.get("ext") or "",
            "webpage_url": info.get("webpage_url") or url,
        }
    )


def cmd_download(msg):
    try:
        import yt_dlp
    except Exception as exc:
        send({"type": "error", "message": "yt-dlp is not installed for this helper (%s). Run install_windows.cmd again." % exc})
        return

    url = msg.get("url") or ""
    if not url:
        send({"type": "error", "message": "No URL given"})
        return

    fmt = msg.get("format") or "best"
    selector = SELECTORS.get(fmt, SELECTORS["best"])
    outdir = msg.get("outdir") or downloads_dir()
    os.makedirs(outdir, exist_ok=True)

    # Direct (sniffed) streams have no useful title/id: their yt-dlp "id" is the
    # whole query string, which overflowed Windows' file-name limit. When the
    # add-on gives us the page title, use a clean timestamped name instead;
    # otherwise cap the default template.
    name = (msg.get("name") or "").strip()
    if name:
        literal = safe_filename(name).replace("%", "%%")
        stamp = time.strftime("%Y%m%d-%H%M%S")
        outtmpl = os.path.join(outdir, "%s (%s).%%(ext)s" % (literal, stamp))
    else:
        outtmpl = os.path.join(outdir, "%(title).120B [%(id).24B].%(ext)s")

    def hook(d):
        status = d.get("status")
        if status == "downloading":
            total = d.get("total_bytes") or d.get("total_bytes_estimate")
            done = d.get("downloaded_bytes")
            percent = None
            if total and done:
                percent = round(done * 100.0 / total, 1)
            elif d.get("fragment_count"):
                percent = round((d.get("fragment_index") or 0) * 100.0 / d["fragment_count"], 1)
            send(
                {
                    "type": "progress",
                    "percent": percent,
                    "speed": d.get("speed"),
                    "eta": d.get("eta"),
                    "filename": os.path.basename(d.get("filename") or ""),
                }
            )
        elif status == "finished":
            send({"type": "status", "msg": "Finishing (merging video + audio)\u2026"})

    def run(with_cookies):
        opts = ytdlp_base_opts()
        opts.update(
            {
                "format": selector,
                "outtmpl": {"default": outtmpl},
                "windowsfilenames": True,
                "retries": 10,
                "fragment_retries": 10,
                "concurrent_fragment_downloads": 4,
                "progress_hooks": [hook],
                "socket_timeout": 30,
            }
        )
        if with_cookies:
            opts["cookiesfrombrowser"] = COOKIES_FROM_BROWSER
        referer = msg.get("referer") or ""
        if referer:
            opts["referer"] = referer
        with yt_dlp.YoutubeDL(opts) as ydl:
            info = ydl.extract_info(url, download=True)
            info = first_entry(info) or {}
            filepath = None
            try:
                filepath = info["requested_downloads"][0]["filepath"]
            except Exception:
                filepath = ydl.prepare_filename(info)
            return filepath

    # Attempt with cookies first; if that fails for any reason, retry once
    # without cookies (fixes signed-in clients that withhold real formats).
    errors = []
    filepath = None
    for with_cookies in (True, False):
        try:
            filepath = run(with_cookies)
            break
        except Exception as exc:
            errors.append(str(exc)[:300])
            log("download attempt failed for %s (%s): %s" % (
                url, "cookies" if with_cookies else "no cookies", traceback.format_exc()))

    if filepath is None:
        send({"type": "error", "message": " | ".join(errors)[:600]})
    else:
        send({"type": "done", "filepath": filepath})


def main():
    msg = read_msg()
    if not msg:
        return
    cmd = msg.get("cmd")
    try:
        if cmd == "ping":
            send({"ok": True, "pong": True, "version": VERSION})
        elif cmd == "probe":
            cmd_probe(msg)
        elif cmd == "download":
            cmd_download(msg)
        else:
            send({"ok": False, "error": "Unknown command: %r" % (cmd,)})
    except Exception as exc:
        log("fatal: %s" % traceback.format_exc())
        try:
            send({"type": "error", "message": str(exc)[:600]})
        except Exception:
            pass


if __name__ == "__main__":
    main()
