#Requires -Version 5.1
<#
    DLEverything - one-time helper setup for Windows.

    What it does:
      1. Creates a private Python environment in  native-host\.venv
      2. Installs yt-dlp into it
      3. Registers the native messaging host for Firefox (current user only)
    Nothing is installed system-wide and no admin rights are needed.
#>
$ErrorActionPreference = 'Stop'

$HostDir      = Split-Path -Parent $MyInvocation.MyCommand.Path
$VenvDir      = Join-Path $HostDir '.venv'
$VenvPy       = Join-Path $VenvDir 'Scripts\python.exe'
$HostBat      = Join-Path $HostDir 'host.bat'
$ManifestPath = Join-Path $HostDir 'ytdl_native.json'
$ReqFile      = Join-Path $HostDir 'requirements.txt'

Write-Host ''
Write-Host '  DLEverything - helper installer' -ForegroundColor Cyan
Write-Host '  -------------------------------' -ForegroundColor Cyan

# --- 1. find Python 3 -----------------------------------------------------
$pyExe = $null
$pyPrefix = @()
if (Get-Command py.exe -ErrorAction SilentlyContinue) {
    try {
        & py -3 --version *> $null
        if ($LASTEXITCODE -eq 0) { $pyExe = 'py'; $pyPrefix = @('-3') }
    } catch { }
}
if (-not $pyExe -and (Get-Command python.exe -ErrorAction SilentlyContinue)) {
    try {
        & python --version *> $null
        if ($LASTEXITCODE -eq 0) { $pyExe = 'python'; $pyPrefix = @() }
    } catch { }
}
if (-not $pyExe) {
    Write-Host '  Python 3 was not found.' -ForegroundColor Red
    Write-Host '  Install it from https://www.python.org/downloads/ (tick "Add python.exe to PATH"),' -ForegroundColor Red
    Write-Host '  then run this installer again.' -ForegroundColor Red
    exit 1
}
Write-Host "  [1/3] Python found: $pyExe $pyPrefix"

# --- 2. venv + yt-dlp ------------------------------------------------------
if (-not (Test-Path $VenvPy)) {
    Write-Host '  [2/3] Creating Python environment...' -ForegroundColor Yellow
    if ($pyPrefix.Count -gt 0) { & $pyExe @pyPrefix -m venv $VenvDir }
    else                      { & $pyExe -m venv $VenvDir }
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the Python venv.' }
} else {
    Write-Host '  [2/3] Python environment already exists, updating yt-dlp...' -ForegroundColor Yellow
}

& $VenvPy -m pip install --upgrade --disable-pip-version-check -q -r $ReqFile
if ($LASTEXITCODE -ne 0) { throw 'pip could not install yt-dlp. Check your internet connection and try again.' }

$ytdlpVersion = (& $VenvPy -c "import yt_dlp; print(yt_dlp.version.__version__)" 2>$null)
Write-Host "        yt-dlp $ytdlpVersion installed."

if (-not (Get-Command ffmpeg.exe -ErrorAction SilentlyContinue)) {
    Write-Host ''
    Write-Host '  WARNING: ffmpeg was not found on PATH.' -ForegroundColor Yellow
    Write-Host '  High-quality downloads (1080p/4K/audio) need it to merge video + audio.' -ForegroundColor Yellow
    Write-Host '  Install with:  winget install Gyan.FFmpeg     (then reopen your terminal)' -ForegroundColor Yellow
    Write-Host ''
}

# --- 3. native messaging manifest + registry ------------------------------
Write-Host '  [3/3] Registering native messaging host for Firefox...' -ForegroundColor Yellow

$manifestJson = (@{
    name               = 'ytdl_native'
    description        = 'DLEverything helper - probes and downloads media via yt-dlp'
    path               = $HostBat
    type               = 'stdio'
    allowed_extensions = @('dleverything@local')
} | ConvertTo-Json -Depth 4)

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($ManifestPath, $manifestJson, $utf8NoBom)

$regKey = 'HKCU:\Software\Mozilla\NativeMessagingHosts\ytdl_native'
New-Item -Path $regKey -Force | Out-Null
Set-Item -Path $regKey -Value $ManifestPath

Write-Host ''
Write-Host '  Done! Helper installed for the current user.' -ForegroundColor Green
Write-Host "  Manifest: $ManifestPath"
Write-Host '  Registry: HKCU\Software\Mozilla\NativeMessagingHosts\ytdl_native'
Write-Host ''
Write-Host '  Next - load the add-on in Firefox:' -ForegroundColor Cyan
Write-Host '    1. Open  about:debugging#/runtime/this-firefox'
Write-Host '    2. Click  "Load Temporary Add-on..."'
Write-Host "    3. Pick   $(Join-Path (Split-Path -Parent $HostDir) 'extension\manifest.json')"
Write-Host ''
Write-Host '  The helper is now ready - no need to run this installer again unless you move folders.' -ForegroundColor Cyan
