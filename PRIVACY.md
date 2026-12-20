# DLEverything Privacy Policy

**Last updated: December 20, 2026**

DLEverything is a Firefox extension plus a separate local helper program for
Windows. This policy explains what the extension and helper access, and where
data goes.

## Short version

- **The developer does not collect, receive, sell, or share your data.** There
  are no analytics, telemetry, advertising, accounts, or developer-operated
  servers.
- Everything happens on your computer. Data is exchanged between Firefox and
  the helper on your PC, and between the helper and the video websites needed
  to download the file you asked for.
- The helper reads your Firefox cookies locally (through `yt-dlp`'s
  `--cookies-from-browser firefox` option) so downloads from websites you are
  signed in to can work. Those cookies are used only for the website involved
  in the download and are never sent to the developer.

## What the extension accesses

- **Current tab URL and title.** Used to label the popup and the detected
  streams. Opening the popup sends the active tab's URL and referer to the
  local helper so `yt-dlp` can look up the page.
- **Media request URLs.** A background script watches network requests in tabs
  for media-looking URLs (`.mp4`, `.m3u8`, `.mpd`, `.m4s`, `.webm`, audio
  files, etc.) so it can list streams the normal extractor misses. This list
  is kept only in memory (at most 25 entries per tab) and is cleared when the
  tab navigates or closes. It is not written to disk or sent anywhere.
- **Your download choices.** When you click a quality button, a stream's
  **Download** button, or **Record this tab**, the extension acts on that
  choice.

The extension declares Firefox data-collection permissions for **Browsing
activity** and **Website content**. That is because the active tab URL, page
title, media URLs, and related page/request information are passed to and
handled outside the extension by the local helper. The helper also reads
Firefox cookies locally on demand for signed-in downloads (cookies fall under
*Website content* in Firefox's taxonomy). The developer never receives any of
this data.

## The local helper

The helper is installed separately by `DLEverything-Setup.zip` into
`%LOCALAPPDATA%\DLEverything` for the current Windows user. It consists of
`host.py` (registered with Firefox under the native-messaging name
`ytdl_native`), a private Python runtime, `yt-dlp`, and `ffmpeg`.

When you use the extension, the helper:

- **Receives** the active tab URL and referer for page lookup, and for a
  download: the media URL, referer, chosen quality format, and optional desired
  filename.
- **Contacts the video website** (and the content delivery servers it uses) to
  look up or fetch the media you asked for. As with any web request, that site
  sees your IP address, request information, and — for sites where you are
  signed in — the cookies needed to authenticate you.
- **Reads Firefox cookies locally** via `yt-dlp --cookies-from-browser firefox`
  to access logged-in or age-gated content. If the signed-in attempt fails, the
  helper retries without cookies. Cookies are only sent to the corresponding
  website as part of that request, never to the developer.
- **Saves downloaded files** to your Downloads folder.
- **Writes an error log** (`host-error.log` in
  `%LOCALAPPDATA%\DLEverything\native-host\`) containing URLs and error
  messages to help diagnose failures. It does not log cookies.

## Network connections made during setup

The one-click setup and helper updates connect directly from your PC to:

- `python.org` — to download a private Python runtime;
- `pypi.org` — to download/update `yt-dlp`;
- `gyan.dev` — to download `ffmpeg` and `ffprobe`.

Those requests are made by PowerShell and `pip`; the providers see your IP
address and standard request information under their own privacy policies.
The extension itself does not download or execute remote code.

## What is stored, and where

- Downloaded media: your Downloads folder.
- Helper runtime and error log: `%LOCALAPPDATA%\DLEverything`.
- One registry value, `HKCU\Software\Mozilla\NativeMessagingHosts\ytdl_native`,
  so Firefox can find the helper.
- The extension keeps its detected-stream list in memory only and does not
  write browsing history to disk.

## Sharing, retention, and control

- The developer has no servers and receives none of your data, so there is
  nothing for the developer to retain, sell, or share.
- The only third parties that receive data are the websites you choose to
  download from and the software providers listed above during setup.
- To stop all processing: disable or remove the add-on in Firefox, quit
  Firefox, delete `%LOCALAPPDATA%\DLEverything`, and delete the registry key
  `HKCU\Software\Mozilla\NativeMessagingHosts\ytdl_native` (the included
  `uninstall_windows.ps1` removes the registry entry).

## Video websites and other services

Downloading from a website is a request to that website made on your behalf.
Its own privacy policy and terms apply. Use DLEverything only for content you
have the right to download.

## Children's privacy

DLEverything is not directed at children under 13, and the developer does not
knowingly collect personal information from anyone.

## Changes to this policy

If this policy changes, the updated text will be published in this repository
and on the add-on's addons.mozilla.org listing, with a new "Last updated"
date.

## Contact

Questions or issues: open an issue at
<https://github.com/securecrack/DLEverything/issues>.
