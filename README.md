# DLEverything

A Firefox add-on + small local helper that downloads the video **currently playing in the active tab** — using [yt-dlp](https://github.com/yt-dlp/yt-dlp) for ~1,700 sites, with media-request sniffing for unknown sites and a real-time tab recorder as a last resort.

```
Firefox add-on (popup UI)  ──native messaging──►  host.py  ──►  yt-dlp  ──►  Downloads/
```

- **Firefox Add-ons (AMO):** <https://addons.mozilla.org/en-US/firefox/addon/dleverything/>
- **Helper download:** [Releases](https://github.com/securecrack/DLEverything/releases/latest) → `DLEverything-Setup.zip`
- **Privacy policy:** [PRIVACY.md](PRIVACY.md)
- **License:** [MIT](LICENSE)

> **Listing status:** v1.0.2 is awaiting Mozilla review on addons.mozilla.org. If the AMO page is not live yet, use the setup below — it installs the helper and a signed copy of the add-on together.

> **The add-on on its own cannot download anything.** Firefox extensions cannot install native programs such as Python or ffmpeg, so Mozilla hosts only the add-on. The Windows helper (`Python` + `yt-dlp` + `ffmpeg`) still comes from `DLEverything-Setup.zip` on the Releases page.

## Install (Windows 10/11 + Firefox 142+)

DLEverything has two parts:

1. **The Firefox add-on** — the toolbar popup and media detection. Install it from [addons.mozilla.org](https://addons.mozilla.org/en-US/firefox/addon/dleverything/), or let the setup below open it for you.
2. **The local helper** — installed by `DLEverything-Setup.cmd`.

Steps:

1. Download **`DLEverything-Setup.zip`** from [Releases](https://github.com/securecrack/DLEverything/releases/latest).
2. Extract the zip, then double-click **`DLEverything-Setup.cmd`**.
3. If Firefox asks to add **DLEverything**, click **Add**. (If you already installed the add-on from AMO, the setup detects it and skips this step.)
4. Pin the icon to the toolbar if needed: puzzle-piece icon → gear next to DLEverything → **Pin to Toolbar**.
5. Play a video and click the **DLEverything** icon.

No admin rights are needed and nothing is installed system-wide. The setup runs for the current user only:

1. Copies the helper into `%LOCALAPPDATA%\DLEverything\native-host`
2. Downloads a private Python 3.12 runtime (`...\python`), the latest **yt-dlp** from PyPI, and **ffmpeg + ffprobe** (`...\bin`) — about 130 MB, one time
3. Registers the native messaging helper at `HKCU\Software\Mozilla\NativeMessagingHosts\ytdl_native`
4. Installs/opens the signed Firefox add-on if it isn't already installed
5. Prints the next steps

Running the setup again updates yt-dlp and the helper code and repairs missing pieces; your downloads are kept.

To remove everything: uninstall **DLEverything** in Firefox (`about:addons`), delete `%LOCALAPPDATA%\DLEverything`, and delete the registry key `HKCU\Software\Mozilla\NativeMessagingHosts\ytdl_native` (or run `native-host\uninstall_windows.ps1`).

## Features

- **yt-dlp engine** — detects the active tab's URL, shows the video title + quality choices (Best, 2160p, 1440p, 1080p, 720p, 480p, Audio only)
- **Firefox cookies** — uses `--cookies-from-browser firefox` locally for logged-in / age-gated / subscriber content, and automatically retries anonymously when a signed-in client withholds formats
- **Media sniffing fallback** — background script watches the tab's network requests for `.mp4`, `.m3u8`, `.mpd`, `.m4s`, `.webm`, `googlevideo`, etc. and lists them as "Detected media streams" with the page title and a quality hint
- **Record-a-tab fallback** — for sites nothing can find: records the selected tab in real time and saves a `.webm`
- **Progress that survives** — the download runs in the helper, so closing the popup doesn't cancel it; reopen the popup to see live progress
- **Local only** — the helper runs on your PC; the developer collects nothing

## Usage

1. Play a video in Firefox.
2. Click the **DLEverything** toolbar icon.
3. **Known site** → the title and quality buttons appear. Pick a quality.
4. **Unknown site / extractor fails** → *Detected media streams* lists media loaded by the tab; click **Download** next to an entry.
5. Nothing found → **Record this tab**, pick the tab in Firefox's picker, then stop and save.

Files are saved to your **Downloads** folder. Helper errors are logged to `%LOCALAPPDATA%\DLEverything\native-host\host-error.log` (dev: `native-host/host-error.log`).

## Privacy

The developer does not collect, receive, sell, or share your data. There are no analytics, telemetry, ads, accounts, or developer servers. Data is exchanged only:

- between Firefox and the local helper on your PC (via native messaging), and
- between the helper (`yt-dlp`) and the video website you asked to download from.

The extension declares Firefox data-collection permissions for **Browsing activity** and **Website content** because the active tab URL/title, media URLs, and related page/request data are passed to and handled outside the extension by the local helper. The helper also reads Firefox cookies locally on demand so signed-in downloads work (cookies fall under *Website content* in Firefox's taxonomy); cookies only go to the relevant website and never to the developer. See [PRIVACY.md](PRIVACY.md) for the full policy.

## What it can't do

- **DRM services** — Netflix, Prime Video, Disney+, Hotstar/Airtel Xstream, Spotify (Widevine/PlayReady). This is intentional; DRM is not bypassed.
- **WebRTC / P2P** — Zoom, Meet, calls.
- The **recording fallback** is real-time and saves non-DRM content as `.webm`.
- The helper and setup are **Windows-only** (the extension code itself is plain WebExtension JS).

## Legal

Downloading content from YouTube (and many other sites) may violate their Terms of Service and may infringe copyright. Use this only for content you own or have the right to download (e.g., your own uploads, public-domain or licensed material). You are responsible for how you use it.

## Development

### 1. Helper (once)

**Windows:** double-click `native-host\install_windows.cmd`

(or in PowerShell: `powershell -ExecutionPolicy Bypass -File native-host\install_windows.ps1`)

This creates `native-host\.venv`, installs `yt-dlp`, and registers the native messaging host under `HKCU\Software\Mozilla\NativeMessagingHosts\ytdl_native`.

**Linux / macOS** (manual, unsupported):

```bash
python3 -m venv native-host/.venv
native-host/.venv/bin/pip install -r native-host/requirements.txt
```

Create the native messaging manifest:

```json
{
  "name": "ytdl_native",
  "description": "DLEverything helper",
  "path": "/absolute/path/to/native-host/host.sh",
  "type": "stdio",
  "allowed_extensions": ["dleverything@local"]
}
```

- Linux: save as `~/.mozilla/native-messaging-hosts/ytdl_native.json`
- macOS: save as `~/Library/Application Support/Mozilla/NativeMessagingHosts/ytdl_native.json`

...and create `host.sh`:

```bash
#!/bin/sh
DIR="$(cd "$(dirname "$0")" && pwd)"
exec "$DIR/.venv/bin/python" "$DIR/host.py"
```

(`chmod +x host.sh`)

### 2. Add-on (Firefox)

**Temporary load (dev):**

1. Open `about:debugging#/runtime/this-firefox`
2. **Load Temporary Add-on…**
3. Pick `extension/manifest.json`

**Or with `web-ext`:**

```bash
npx web-ext run --source-dir extension
```

After changing files in `extension/`, click **Reload** next to DLEverything in `about:debugging`. The helper (`host.py`) is read fresh on every call, so no reload is needed for helper-only changes.

### 3. Building the setup / signing

Firefox only permanently installs add-ons that Mozilla has signed. Two channels exist:

- **listed** — public on addons.mozilla.org, reviewed by Mozilla (this project's AMO listing)
- **unlisted** — self-distributed; signed automatically, not shown on AMO. The setup zip bundles an unlisted-signed `.xpi` (so the add-on installs even without AMO, and AMO's copy has the same ID so upgrades work).

You need free AMO API credentials (enable 2FA on your Mozilla account, then <https://addons.mozilla.org/developers/addon/api/key/>). To build the single-file installer:

```powershell
# signs the add-on via the unlisted channel with web-ext, then builds the installer
$env:WEB_EXT_API_KEY    = 'user:12345678:123'
$env:WEB_EXT_API_SECRET = '...'
powershell -NoProfile -ExecutionPolicy Bypass -File installer\make_payload.ps1

# reuse an already signed .xpi (no re-signing, no keys needed)
powershell -NoProfile -ExecutionPolicy Bypass -File installer\make_payload.ps1 -SkipSign

# bundle a specific signed .xpi (for example the AMO-signed listed version)
powershell -NoProfile -ExecutionPolicy Bypass -File installer\make_payload.ps1 -XpiPath C:\path\to\addon.xpi
```

Outputs in `dist\`:

- `DLEverything-Setup.cmd` — the single-file installer
- `DLEverything-Setup.zip` — the same file zipped (upload this to Releases)

> Bump `version` in `extension/manifest.json` before each new signing or listed submission — AMO rejects a version number it has already accepted.
>
> `-AllowUnsigned` exists only for local testing: the output is named `...-UNSIGNED.cmd` and Firefox refuses to install the add-on from it.

### Project layout

```
DLEverything/
├─ extension/                 Firefox WebExtension (Manifest V2)
│  ├─ manifest.json
│  ├─ LICENSE                  MIT (packaged inside the .xpi too)
│  ├─ background.js           media sniffing + native messaging + job state
│  ├─ popup.html/.css/.js     popup UI
│  ├─ recorder.html/.js       real-time tab recorder fallback
│  └─ icons/
├─ native-host/               Native messaging host + yt-dlp
│  ├─ host.py                 protocol (ping / probe / download), bundled-ffmpeg detection
│  ├─ host.bat                launcher: bundled Python → .venv → python on PATH
│  ├─ requirements.txt
│  ├─ install_windows.ps1/.cmd   developer install (uses system Python + .venv)
│  └─ uninstall_windows.ps1
├─ installer/                 one-click distribution
│  ├─ install.ps1             runs on the user's PC (private Python, yt-dlp, ffmpeg, registry, add-on)
│  ├─ make_payload.ps1        signs with Mozilla + builds the single-file setup in dist\
│  └─ build_friend_setup.cmd  double-click: prompts for AMO API key/secret, then builds
├─ dist/                      generated output (gitignored): DLEverything-Setup.zip / .cmd
├─ LICENSE                    MIT
├─ PRIVACY.md                 privacy policy
└─ README.md
```

## Troubleshooting

| Problem | Fix |
|---|---|
| Popup says **Helper not installed** | Download `DLEverything-Setup.zip` from [Releases](https://github.com/securecrack/DLEverything/releases/latest), run `DLEverything-Setup.cmd`, then reopen the popup. Dev: run `native-host\install_windows.cmd` |
| *yt-dlp could not recognise this page* | Use *Detected media streams*, or *Record this tab* (hover the message under the heading to see the actual yt-dlp error) |
| 1080p fails to merge (dev) | Install ffmpeg and make sure `ffmpeg.exe` is on PATH, then reopen Firefox. The setup bundles ffmpeg automatically |
| Setup built but add-on can't be added ("not verified" / "corrupt") | The package was built unsigned. Build without `-AllowUnsigned`, using a signed `.xpi` |
| Firefox didn't show the Add prompt | `about:addons` → gear → **Install Add-on From File…** → the setup log prints the exact copied `.xpi` path (under `%LOCALAPPDATA%\DLEverything`) |
| yt-dlp suddenly breaking on a site | Rerun the setup (or `native-host\.venv\Scripts\python.exe -m pip install -U yt-dlp` in dev). The setup updates yt-dlp automatically |
| Setup fails | Read the red message; details are in `%LOCALAPPDATA%\DLEverything\install-error.log`. Re-run the setup — finished steps are skipped |
| Nothing works after moving the dev folder | Re-run `install_windows.cmd` (the native manifest stores an absolute path) |

## License

[MIT](LICENSE) © 2026 DLEverything contributors
