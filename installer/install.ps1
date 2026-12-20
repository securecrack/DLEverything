#Requires -Version 5.1
<#
    DLEverything - one-click setup (runs on the friend's PC).

    What it does (no admin rights, no system-wide installs):
      1. Copies the helper files into  %LOCALAPPDATA%\DLEverything
      2. Downloads a private Python runtime (embeddable, ~11 MB) into that folder
      3. Downloads yt-dlp from PyPI into that runtime
      4. Downloads ffmpeg (ffmpeg.exe + ffprobe.exe) into  <InstallDir>\bin
      5. Registers the native messaging helper for the current Firefox user
      6. Opens Firefox with the signed add-on so the user only clicks "Add"

    Safe to run again: it updates yt-dlp and repairs missing pieces.

    Parameters used by the build script / for local testing:
      -InstallDir    install somewhere else (default: %LOCALAPPDATA%\DLEverything)
      -PayloadDir    folder containing host.py, host.bat, DLEverything.xpi
      -XpiPath       explicit .xpi path (default: DLEverything.xpi in payload)
      -SkipAddon     do not copy / launch the add-on
      -SkipRegistry  do not write the HKCU registry entry
      -Force         re-download / re-extract Python and ffmpeg
#>
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'DLEverything'),
    [string]$PayloadDir = $PSScriptRoot,
    [string]$XpiPath = '',
    [switch]$SkipAddon,
    [switch]$SkipRegistry,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

$PY_VERSION = '3.12.10'
$PY_MM      = '312'
$PY_ZIP_URL = "https://www.python.org/ftp/python/$PY_VERSION/python-$PY_VERSION-embed-amd64.zip"
$FFMPEG_URL = 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip'
$ADDON_ID   = 'dleverything@local'
$HOST_NAME  = 'ytdl_native'

$InstallDir = [IO.Path]::GetFullPath($InstallDir)
$cacheDir   = Join-Path $InstallDir 'cache'
$exitCode   = 0

# Clicking inside a classic console window selects text and PAUSES the running
# program (QuickEdit mode). Turn QuickEdit off for this window so impatient
# clicks can never freeze the setup.
try {
    Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class DleSetupConsole {
    [DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int nStdHandle);
    [DllImport("kernel32.dll")] public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
    [DllImport("kernel32.dll")] public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
    public static void DisableQuickEdit() {
        IntPtr h = GetStdHandle(-10); // STD_INPUT_HANDLE
        uint mode;
        if (GetConsoleMode(h, out mode)) {
            mode &= ~0x0040u; // ENABLE_QUICK_EDIT_MODE
            mode |= 0x0080u;  // ENABLE_EXTENDED_FLAGS
            SetConsoleMode(h, mode);
        }
    }
}
'@
    [DleSetupConsole]::DisableQuickEdit()
} catch { }

function Say([string]$Message, [string]$Color = 'Gray') {
    Write-Host ("  " + $Message) -ForegroundColor $Color
}
function Step([string]$Message) {
    Write-Host ""
    Write-Host ("[*] " + $Message) -ForegroundColor Cyan
}
function Fail([string]$Message) {
    throw $Message
}

function Get-PayloadFile([string[]]$Names) {
    foreach ($n in $Names) {
        $p = Join-Path $PayloadDir $n
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}

function Save-Url([string]$Url, [string]$Destination) {
    $tmp = $Destination + '.part'
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        $resp = $null; $in = $null; $out = $null
        try {
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
            $req = [System.Net.HttpWebRequest]::Create($Url)
            $req.UserAgent = 'Mozilla/5.0 (DLEverythingSetup)'
            $req.Timeout = 60000
            $req.ReadWriteTimeout = 60000
            $req.AllowAutoRedirect = $true
            $resp = $req.GetResponse()
            $total = $resp.ContentLength
            $in = $resp.GetResponseStream()
            $out = [System.IO.File]::Create($tmp)
            $buf = New-Object byte[] 262144
            [long]$done = 0
            $lastReport = [DateTime]::UtcNow
            while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
                $out.Write($buf, 0, $n)
                $done += $n
                $now = [DateTime]::UtcNow
                if (($now - $lastReport).TotalMilliseconds -ge 700) {
                    $mb = [math]::Round($done / 1MB, 1)
                    if ($total -gt 0) {
                        $pct = [math]::Min(100, [math]::Floor($done * 100 / $total))
                        Write-Host ("`r      " + $mb + " / " + [math]::Round($total / 1MB, 1) + " MB (" + $pct + "%)      ") -NoNewline
                    } else {
                        Write-Host ("`r      " + $mb + " MB downloaded      ") -NoNewline
                    }
                    $lastReport = $now
                }
            }
            $out.Close(); $out = $null
            $in.Close(); $in = $null
            $resp.Close(); $resp = $null
            Write-Host ("`r      " + [math]::Round($done / 1MB, 1) + " MB downloaded                ")
            if ($done -lt 1000) { throw 'the downloaded file is empty' }
            Move-Item -LiteralPath $tmp -Destination $Destination -Force
            return
        } catch {
            if ($out) { try { $out.Close() } catch { } }
            if ($in) { try { $in.Close() } catch { } }
            if ($resp) { try { $resp.Close() } catch { } }
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
            if ($attempt -eq 2) { throw ("Download failed: " + $Url + "  (" + $_.Exception.Message + ")") }
            Write-Host "      Download interrupted, retrying..."
            Start-Sleep -Seconds 2
        }
    }
}

function Get-YtdlpVersion([string]$PythonExe) {
    try {
        $out = & $PythonExe -c "import yt_dlp,sys; sys.stdout.write(yt_dlp.version.__version__)" 2>$null | Out-String
        return $out.Trim()
    } catch {
        return ''
    }
}

function Get-Sha256([string]$Path) {
    try {
        $sha = [System.Security.Cryptography.SHA256]::Create()
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try { return [BitConverter]::ToString($sha.ComputeHash($fs)).Replace('-', '') }
        finally { $fs.Close(); $sha.Dispose() }
    } catch {
        return ''
    }
}

function Get-XpiVersion([string]$Path) {
    try {
        Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Read)
            try {
                $entry = $zip.Entries | Where-Object { $_.FullName -eq 'manifest.json' } | Select-Object -First 1
                if (-not $entry) { return '' }
                $sr = New-Object System.IO.StreamReader($entry.Open())
                try {
                    $m = $sr.ReadToEnd() | ConvertFrom-Json
                    return [string]$m.version
                } finally { $sr.Dispose() }
            } finally { $zip.Dispose() }
        } finally { $fs.Dispose() }
    } catch {
        return ''
    }
}

function Get-InstalledAddonVersion([string]$Id) {
    # Look in Firefox's own add-on registry rather than trusting a marker file:
    # if the user removed or never confirmed the add-on, a rerun must hand the
    # XPI to Firefox again. Returns the installed version, or '' if absent.
    $found = ''
    foreach ($base in @($env:APPDATA, $env:LOCALAPPDATA)) {
        $root = Join-Path $base 'Mozilla\Firefox\Profiles'
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
            $ej = Join-Path $dir.FullName 'extensions.json'
            if (-not (Test-Path -LiteralPath $ej)) { continue }
            try {
                $raw = [System.IO.File]::ReadAllText($ej)
                $json = $raw | ConvertFrom-Json
                foreach ($a in @($json.addons)) {
                    if ($a -and ([string]$a.id -eq $Id)) {
                        $v = [string]$a.version
                        if ($v) { $found = $v }
                    }
                }
            } catch { }
        }
    }
    return $found
}

function Copy-XpiSafe([string]$Source, [string]$Dir) {
    $main = Join-Path $Dir 'DLEverything.xpi'
    if (Test-Path -LiteralPath $main) {
        $a = Get-Sha256 $Source
        $b = Get-Sha256 $main
        if ($a -and $a -eq $b) { return $main }   # identical package already there, no overwrite needed
    }
    try {
        Copy-Item -LiteralPath $Source -Destination $main -Force -ErrorAction Stop
        return $main
    } catch {
        # Firefox may still have the old package mapped/open; use a fresh filename.
        $alt = Join-Path $Dir ("DLEverything-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.xpi')
        Copy-Item -LiteralPath $Source -Destination $alt -Force -ErrorAction Stop
        return $alt
    }
}

function Find-Firefox {
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($root in @(
        'HKLM:\SOFTWARE\Mozilla\Mozilla Firefox',
        'HKLM:\SOFTWARE\WOW6432Node\Mozilla\Mozilla Firefox',
        'HKCU:\SOFTWARE\Mozilla\Mozilla Firefox'
    )) {
        try {
            if (Test-Path $root) {
                $ver = (Get-ItemProperty -Path $root -ErrorAction SilentlyContinue).CurrentVersion
                if ($ver) {
                    $main = Join-Path $root ($ver + '\Main')
                    if (Test-Path $main) {
                        $d = (Get-ItemProperty -Path $main -ErrorAction SilentlyContinue).'Install Directory'
                        if ($d) { $candidates.Add((Join-Path $d 'firefox.exe')) }
                    }
                }
            }
        } catch { }
    }
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA)) {
        if ($base) { $candidates.Add((Join-Path $base 'Mozilla Firefox\firefox.exe')) }
    }
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    return $null
}

function Write-Log([string]$Message) {
    try {
        if (-not (Test-Path -LiteralPath $InstallDir)) { New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null }
        $line = "[" + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + "] " + $Message
        Add-Content -LiteralPath (Join-Path $InstallDir 'install-error.log') -Value $line -Encoding UTF8
    } catch { }
}

try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    Write-Host ""
    Write-Host "  DLEverything Setup" -ForegroundColor Cyan
    Write-Host "  ------------------" -ForegroundColor Cyan
    Say "Install folder: $InstallDir"
    Say "First-time setup downloads about 130 MB (one time). Please wait..." 'DarkGray'

    New-Item -ItemType Directory -Force -Path $InstallDir, $cacheDir | Out-Null
    $hostDir = Join-Path $InstallDir 'native-host'
    $binDir  = Join-Path $InstallDir 'bin'
    $pyDir   = Join-Path $InstallDir 'python'
    $pyExe   = Join-Path $pyDir 'python.exe'
    $siteDir = Join-Path $pyDir 'Lib\site-packages'
    New-Item -ItemType Directory -Force -Path $hostDir, $binDir | Out-Null

    # ------------------------------------------------------------------ 1/5
    Step "1/5  Copying helper files..."
    $hostBatSrc = Get-PayloadFile @('host.bat')
    $hostPySrc  = Get-PayloadFile @('host.py')
    if (-not $hostBatSrc -or -not $hostPySrc) {
        Fail "Installer payload is incomplete (host.py / host.bat missing next to install.ps1)."
    }
    Copy-Item -LiteralPath $hostBatSrc -Destination (Join-Path $hostDir 'host.bat') -Force
    Copy-Item -LiteralPath $hostPySrc  -Destination (Join-Path $hostDir 'host.py')  -Force
    Say "Done." 'DarkGray'

    # ------------------------------------------------------------------ 2/5
    Step "2/5  Setting up Python runtime $PY_VERSION (private copy, nothing installed system-wide)..."
    if ($Force -and (Test-Path -LiteralPath $pyDir)) { Remove-Item -LiteralPath $pyDir -Recurse -Force }
    if (-not (Test-Path -LiteralPath $pyExe)) {
        $pyZip = Join-Path $cacheDir 'python-embed.zip'
        if (-not (Test-Path -LiteralPath $pyZip) -or (Get-Item -LiteralPath $pyZip).Length -lt 1000000) {
            Say "Downloading Python runtime (~11 MB)..."
            Save-Url $PY_ZIP_URL $pyZip
        }
        Say "Extracting Python runtime..."
        if (Test-Path -LiteralPath $pyDir) { Remove-Item -LiteralPath $pyDir -Recurse -Force }
        [System.IO.Compression.ZipFile]::ExtractToDirectory($pyZip, $pyDir)
        # Let the embedded runtime import packages from Lib\site-packages.
        $pth = Join-Path $pyDir ("python" + $PY_MM + '._pth')
        $pthText = "python$PY_MM.zip`r`n.`r`nLib\site-packages`r`nimport site`r`n"
        [System.IO.File]::WriteAllText($pth, $pthText, (New-Object System.Text.ASCIIEncoding))
        if (-not (Test-Path -LiteralPath $pyExe)) { Fail "Python runtime could not be extracted." }
    }
    Say "Python runtime ready." 'DarkGray'

    # ------------------------------------------------------------------ 3/5
    Step "3/5  Installing yt-dlp (the download engine - supports 1,700+ sites)..."
    $meta = Invoke-RestMethod -Uri 'https://pypi.org/pypi/yt-dlp/json' -UseBasicParsing -TimeoutSec 90 `
        -Headers @{ 'User-Agent' = 'DLEverythingSetup' }
    $latest = [string]$meta.info.version
    $wheel = $null
    foreach ($u in @($meta.urls)) {
        if ($u.filename -match '\.whl$' -and $u.filename -match 'py3-none-any') { $wheel = $u; break }
    }
    if (-not $wheel) { foreach ($u in @($meta.urls)) { if ($u.filename -match '\.whl$') { $wheel = $u; break } } }
    if (-not $wheel) { Fail "Could not find a yt-dlp package on PyPI." }

    $current = Get-YtdlpVersion $pyExe
    if ($Force -or $current -ne $latest) {
        $wheelZip = Join-Path $cacheDir ("yt-dlp-" + $latest + '.zip')
        if (-not (Test-Path -LiteralPath $wheelZip) -or (Get-Item -LiteralPath $wheelZip).Length -lt 100000) {
            Say "Downloading yt-dlp $latest (~2 MB)..."
            Save-Url ([string]$wheel.url) $wheelZip
        }
        if (Test-Path -LiteralPath $siteDir) { Remove-Item -LiteralPath $siteDir -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $siteDir | Out-Null
        [System.IO.Compression.ZipFile]::ExtractToDirectory($wheelZip, $siteDir)
        $current = Get-YtdlpVersion $pyExe
        if (-not $current) { Fail "yt-dlp did not install correctly." }
        Say "yt-dlp $current installed." 'DarkGray'
    } else {
        Say "yt-dlp $current is already up to date." 'DarkGray'
    }

    # ------------------------------------------------------------------ 4/5
    Step "4/5  Checking ffmpeg (merges video + audio for HD downloads)..."
    $ffmpegExe = Join-Path $binDir 'ffmpeg.exe'
    $ffprobeExe = Join-Path $binDir 'ffprobe.exe'
    if ($Force -or -not (Test-Path -LiteralPath $ffmpegExe)) {
        $ffZip = Join-Path $cacheDir 'ffmpeg.zip'
        if (-not (Test-Path -LiteralPath $ffZip) -or (Get-Item -LiteralPath $ffZip).Length -lt 10000000) {
            Say "Downloading ffmpeg (~115 MB, one time) - this is the slow part..." 'Yellow'
            Save-Url $FFMPEG_URL $ffZip
        }
        Say "Extracting ffmpeg..."
        if (Test-Path -LiteralPath $ffmpegExe) { Remove-Item -LiteralPath $ffmpegExe -Force }
        if (Test-Path -LiteralPath $ffprobeExe) { Remove-Item -LiteralPath $ffprobeExe -Force }
        $zip = [System.IO.Compression.ZipFile]::OpenRead($ffZip)
        try {
            foreach ($entry in $zip.Entries) {
                if ($entry.Name -ieq 'ffmpeg.exe' -or $entry.Name -ieq 'ffprobe.exe') {
                    $target = Join-Path $binDir $entry.Name
                    [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
                }
            }
        } finally {
            $zip.Dispose()
        }
        if (-not (Test-Path -LiteralPath $ffmpegExe)) { Fail "ffmpeg could not be extracted from the download." }
        Say "ffmpeg installed." 'DarkGray'
    } else {
        Say "ffmpeg is already installed." 'DarkGray'
    }
    try {
        $ffver = (& $ffmpegExe -version 2>$null | Select-Object -First 1)
        if ($ffver) { Say ("ffmpeg version: " + $ffver) 'DarkGray' }
    } catch { }

    # ------------------------------------------------------------------ 5/5
    Step "5/5  Registering the helper with Firefox (current user only)..."
    $manifestPath = Join-Path $InstallDir "$HOST_NAME.json"
    if (-not $SkipRegistry) {
        $manifest = [ordered]@{
            name               = $HOST_NAME
            description        = 'DLEverything helper - probes and downloads media via yt-dlp'
            path               = (Join-Path $hostDir 'host.bat')
            type               = 'stdio'
            allowed_extensions = @($ADDON_ID)
        } | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($manifestPath, $manifest, (New-Object System.Text.UTF8Encoding($false)))

        $regPath = "HKCU:\Software\Mozilla\NativeMessagingHosts\$HOST_NAME"
        New-Item -Path $regPath -Force | Out-Null
        Set-Item -Path $regPath -Value $manifestPath
        Say "Registered as Firefox helper '$HOST_NAME'." 'DarkGray'
    } else {
        Say "Skipped registry registration (-SkipRegistry)." 'DarkGray'
    }

    # ------------------------------------------------------------ add-on
    $savedXpi = ''
    $installedVersion = ''
    if ($SkipAddon) {
        Step "Skipped add-on install (-SkipAddon)."
    } else {
        Step "Finishing: installing the Firefox add-on..."
        $xpi = $XpiPath
        if (-not $xpi) {
            $xpi = Get-PayloadFile @('DLEverything.xpi')
            if (-not $xpi) {
                $found = @(Get-ChildItem -LiteralPath $PayloadDir -Filter '*.xpi' -ErrorAction SilentlyContinue | Select-Object -First 1)
                if ($found.Count -gt 0) { $xpi = $found[0].FullName }
            }
        }
        if (-not $xpi -or -not (Test-Path -LiteralPath $xpi)) {
            Say "No add-on package (DLEverything.xpi) is included in this installer." 'Yellow'
            Say "The helper is ready, but the add-on has not been signed/bundled yet." 'Yellow'
            $exitCode = 2
        } else {
            $installedVersion = Get-InstalledAddonVersion $ADDON_ID
            if ($installedVersion) {
                # Any version counts (for example one installed from addons.mozilla.org).
                # Never replace a newer AMO install with the copy bundled in this setup.
                Say ("The add-on is already installed in Firefox (v" + $installedVersion + ") - skipping.") 'DarkGray'
                $exitCode = 0
            } else {
                $savedXpi = Copy-XpiSafe $xpi $InstallDir
                $ffExe = Find-Firefox
                if (-not $ffExe) {
                    Say "Firefox was not found on this PC." 'Yellow'
                    Say "Everything else is installed. Install Firefox from https://www.mozilla.org/firefox/" 'Yellow'
                    Say "then run this setup again (or open '$savedXpi' with Firefox)." 'Yellow'
                    $exitCode = 2
                } else {
                    Say "Opening Firefox - click 'Add' when Firefox asks to add DLEverything." 'White'
                    Start-Process -FilePath $ffExe -ArgumentList ('"' + $savedXpi + '"')
                    $exitCode = 0
                }
            }
        }
    }

    if ($exitCode -eq 0 -and -not $SkipAddon) {
        # Cache not needed after a successful setup.
        try { if (Test-Path -LiteralPath $cacheDir) { Remove-Item -LiteralPath $cacheDir -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
        Write-Host ""
        Write-Host "  Setup complete!" -ForegroundColor Green
        Write-Host ""
        Write-Host "  NEXT STEPS (in Firefox):" -ForegroundColor White
        if ($installedVersion) {
            Write-Host ("   1. DLEverything is already in Firefox (v" + $installedVersion + ") - nothing to add.") -ForegroundColor White
            Write-Host "   2. Play a video, then click the DLEverything icon in the toolbar." -ForegroundColor White
        } else {
            Write-Host "   1. Firefox opens a page asking to add 'DLEverything' -> click 'Add'." -ForegroundColor White
            Write-Host "   2. Play a video, then click the DLEverything icon in the toolbar." -ForegroundColor White
        }
        Write-Host "      (Don't see the icon? Click the puzzle-piece icon, click the gear next" -ForegroundColor DarkGray
        Write-Host "       to DLEverything, then 'Pin to Toolbar'.)" -ForegroundColor DarkGray
        Write-Host "   3. Pick a quality button (or 'Record this tab' if the site isn't recognised)." -ForegroundColor White
        Write-Host "      Saved files go to your Downloads folder." -ForegroundColor White
        Write-Host ""
        if (-not $installedVersion) {
            $hintXpi = if ($savedXpi) { $savedXpi } else { Join-Path $InstallDir 'DLEverything.xpi' }
            Write-Host "   No Add prompt / not in Firefox? Open about:addons -> gear icon ->" -ForegroundColor DarkGray
            Write-Host ("   'Install Add-on From File...' -> " + $hintXpi) -ForegroundColor DarkGray
            Write-Host ""
        }
        Write-Host "   Tip: run this setup again anytime to update yt-dlp." -ForegroundColor DarkGray
        Write-Host ""
    } elseif ($exitCode -eq 2) {
        Write-Host ""
        Write-Host "  Setup finished with a small manual step remaining (see the yellow notes above)." -ForegroundColor Yellow
        Write-Host ""
    }
} catch {
    $message = $_.Exception.Message
    Write-Log ("SETUP FAILED: " + $message + "`r`n" + $_.ScriptStackTrace)
    Write-Host ""
    Write-Host ("  Setup failed: " + $message) -ForegroundColor Red
    Write-Host "  Details were saved to: " + (Join-Path $InstallDir 'install-error.log') -ForegroundColor DarkGray
    Write-Host "  Check your internet connection and run the setup again." -ForegroundColor DarkGray
    Write-Host ""
    $exitCode = 1
}

exit $exitCode
