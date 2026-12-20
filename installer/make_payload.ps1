#Requires -Version 5.1
<#
    DLEverything - builds the single-file setup you send to a friend.

    What it produces:
      dist\DLEverything-Setup.cmd   <- one file; friend double-clicks it
      dist\DLEverything-Setup.zip   <- same file zipped (easier to send in chat/email)

    Signing (one time, free):
      Firefox only permanently installs add-ons signed by Mozilla (unlisted channel).
      1. Create a free account at https://addons.mozilla.org and enable two-factor
         authentication on your Mozilla account (required for API keys).
      2. Open https://addons.mozilla.org/developers/addon/api/key/ and generate
         API credentials. You get an API key (JWT issuer) and an API secret.
      3. Run the build with those values, either by double-clicking
         installer\build_friend_setup.cmd  (prompts for them), or:

           $env:WEB_EXT_API_KEY    = 'user:12345678:123'
           $env:WEB_EXT_API_SECRET = '...'
           powershell -NoProfile -ExecutionPolicy Bypass -File installer\make_payload.ps1

      Reuse a signed .xpi you already have without signing again:
           ... make_payload.ps1 -SkipSign
      Or point at a specific .xpi:
           ... make_payload.ps1 -XpiPath 'path\to\addon.xpi'

      -AllowUnsigned builds a test-only package (Firefox will refuse to install the
      add-on from it, but the helper part can be tested).
#>
param(
    [string]$ApiKey = $env:WEB_EXT_API_KEY,
    [string]$ApiSecret = $env:WEB_EXT_API_SECRET,
    [string]$XpiPath = '',
    [switch]$SkipSign,
    [switch]$AllowUnsigned
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Repo       = Split-Path -Parent $PSScriptRoot
$ExtDir     = Join-Path $Repo 'extension'
$HostDir    = Join-Path $Repo 'native-host'
$DistDir    = Join-Path $Repo 'dist'
$SignedDir  = Join-Path $DistDir 'signed'
$StageDir   = Join-Path $DistDir '_stage'
$PayloadZip = Join-Path $DistDir '_payload.zip'
$UnsignedDir = Join-Path $DistDir '_unsigned'

New-Item -ItemType Directory -Force -Path $DistDir, $SignedDir | Out-Null

function Invoke-Sign {
    Write-Host "[*] Signing the add-on with Mozilla (unlisted channel)..." -ForegroundColor Cyan
    if (-not (Test-Path -LiteralPath $ExtDir)) { throw "extension folder not found: $ExtDir" }
    Get-ChildItem -LiteralPath $SignedDir -Filter '*.xpi' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue

    $npx = (Get-Command npx.cmd -ErrorAction SilentlyContinue).Source
    if (-not $npx) { $npx = 'npx.cmd' }
    & $npx --yes 'web-ext@latest' sign --source-dir $ExtDir --artifacts-dir $SignedDir `
        --channel unlisted --api-key $ApiKey --api-secret $ApiSecret 2>&1 |
        ForEach-Object { Write-Host ("    " + $_) }
    if ($LASTEXITCODE -ne 0) {
        throw "Mozilla signing failed. Check the API key/secret, internet connection, and that 2FA is enabled on the Mozilla account."
    }
    $newest = Get-ChildItem -LiteralPath $SignedDir -Filter '*.xpi' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $newest) { throw "Signing finished but Mozilla returned no .xpi file." }
    $stable = Join-Path $SignedDir 'DLEverything-signed.xpi'
    if ($newest.FullName -ne $stable) {
        if (Test-Path -LiteralPath $stable) { Remove-Item -LiteralPath $stable -Force }
        Move-Item -LiteralPath $newest.FullName -Destination $stable -Force
    }
    return [string]$stable
}

# ------------------------------------------------------------------ 1. signed add-on
$signedXpi = $null
if ($XpiPath) {
    if (-not (Test-Path -LiteralPath $XpiPath)) { throw "XPI not found: $XpiPath" }
    $signedXpi = (Resolve-Path -LiteralPath $XpiPath).Path
    Write-Host "[*] Using add-on package: $signedXpi" -ForegroundColor Cyan
} elseif (-not $SkipSign -and $ApiKey -and $ApiSecret) {
    $signedXpi = Invoke-Sign
    Write-Host "[+] Signed add-on: $signedXpi" -ForegroundColor Green
} else {
    $existing = @(Get-ChildItem -LiteralPath $SignedDir -Filter '*.xpi' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending)
    if ($existing.Count -gt 0) {
        $signedXpi = $existing[0].FullName
        Write-Host "[*] Using existing signed add-on: $signedXpi" -ForegroundColor Cyan
    } elseif ($AllowUnsigned) {
        Write-Host "[!] No signed add-on available - building an UNSIGNED test package." -ForegroundColor Yellow
    } else {
        Write-Host ""
        Write-Host "  No signed add-on found." -ForegroundColor Yellow
        Write-Host ""
        Write-Host "  Firefox refuses to permanently install unsigned add-ons, so the add-on" -ForegroundColor Yellow
        Write-Host "  must be signed once (free, unlisted = not published publicly):" -ForegroundColor Yellow
        Write-Host ""
        Write-Host "   1. Log in / sign up at https://addons.mozilla.org" -ForegroundColor White
        Write-Host "      and enable two-factor authentication on your Mozilla account." -ForegroundColor White
        Write-Host "   2. Generate API credentials at:" -ForegroundColor White
        Write-Host "      https://addons.mozilla.org/developers/addon/api/key/" -ForegroundColor White
        Write-Host "   3. Double-click  installer\build_friend_setup.cmd  and paste the" -ForegroundColor White
        Write-Host "      API key and API secret when asked." -ForegroundColor White
        Write-Host ""
        Write-Host "  (Details are also in the README under 'Give it to a friend'.)" -ForegroundColor DarkGray
        Write-Host ""
        exit 1
    }
}

# ------------------------------------------------------------------ 2. payload files
Write-Host "[*] Staging installer payload..." -ForegroundColor Cyan
if (Test-Path -LiteralPath $StageDir) { Remove-Item -LiteralPath $StageDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $StageDir | Out-Null

Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'install.ps1') -Destination (Join-Path $StageDir 'install.ps1') -Force
Copy-Item -LiteralPath (Join-Path $HostDir 'host.py')        -Destination (Join-Path $StageDir 'host.py')        -Force
Copy-Item -LiteralPath (Join-Path $HostDir 'host.bat')       -Destination (Join-Path $StageDir 'host.bat')       -Force

$unsigned = $false
$xpiToInclude = $signedXpi
if (-not $xpiToInclude) {
    $unsigned = $true
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if (Test-Path -LiteralPath $UnsignedDir) { Remove-Item -LiteralPath $UnsignedDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $UnsignedDir | Out-Null
    $xpiToInclude = Join-Path $UnsignedDir 'DLEverything-unsigned.xpi'
    [System.IO.Compression.ZipFile]::CreateFromDirectory($ExtDir, $xpiToInclude)
}
Copy-Item -LiteralPath $xpiToInclude -Destination (Join-Path $StageDir 'DLEverything.xpi') -Force

Add-Type -AssemblyName System.IO.Compression.FileSystem
if (Test-Path -LiteralPath $PayloadZip) { Remove-Item -LiteralPath $PayloadZip -Force }
[System.IO.Compression.ZipFile]::CreateFromDirectory($StageDir, $PayloadZip)

# ------------------------------------------------------------------ 3. self-extracting .cmd
Write-Host "[*] Building single-file setup..." -ForegroundColor Cyan

$header = @'
@echo off
setlocal
title DLEverything Setup
set "TMPD=%TEMP%\DLEverythingSetup"
set "SELF=%~f0"
if exist "%TMPD%" rmdir /s /q "%TMPD%"
mkdir "%TMPD%" >nul 2>&1
echo.
echo   DLEverything - one-click setup
echo   ----------------------------------------
echo   Unpacking installer, please wait...
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; $t=[IO.File]::ReadAllText($env:SELF); $i=$t.LastIndexOf('::DLEVERYTHING_PAYLOAD::'); if ($i -lt 0) { throw 'payload missing' }; $b=($t.Substring($i+24) -replace '[^A-Za-z0-9+/=]',''); [IO.File]::WriteAllBytes($env:TMPD+'\payload.zip',[Convert]::FromBase64String($b)); Expand-Archive -LiteralPath ($env:TMPD+'\payload.zip') -DestinationPath $env:TMPD -Force"
if errorlevel 1 goto unpackfail
powershell -NoProfile -ExecutionPolicy Bypass -File "%TMPD%\install.ps1"
set "RC=%ERRORLEVEL%"
rmdir /s /q "%TMPD%" >nul 2>&1
echo.
if not "%RC%"=="0" goto setupfail
echo   You can close this window now.
pause >nul
exit /b 0
:unpackfail
echo.
echo   Could not unpack the installer. Please download it again.
echo   Press any key to close.
pause >nul
exit /b 1
:setupfail
echo   Setup did not finish - please read the messages above.
echo   Press any key to close.
pause >nul
exit /b 1
'@
$header = ($header -replace "`r?`n", "`r`n").TrimEnd("`r", "`n")

$b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($PayloadZip))
$sb = New-Object System.Text.StringBuilder
for ($i = 0; $i -lt $b64.Length; $i += 76) {
    $len = [Math]::Min(76, $b64.Length - $i)
    [void]$sb.AppendLine($b64.Substring($i, $len))
}

$suffix = ''
if ($unsigned) { $suffix = '-UNSIGNED' }
$outCmd = Join-Path $DistDir ("DLEverything-Setup$suffix.cmd")
$outZip = Join-Path $DistDir ("DLEverything-Setup$suffix.zip")

$cmdText = $header + "`r`n::DLEVERYTHING_PAYLOAD::`r`n" + $sb.ToString()
[System.IO.File]::WriteAllText($outCmd, $cmdText, (New-Object System.Text.ASCIIEncoding))

if (Test-Path -LiteralPath $outZip) { Remove-Item -LiteralPath $outZip -Force }
Compress-Archive -LiteralPath $outCmd -DestinationPath $outZip -Force

# Clean intermediate files.
Remove-Item -LiteralPath $StageDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $PayloadZip -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $UnsignedDir -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ""
Write-Host ("[+] Built: " + $outCmd) -ForegroundColor Green
Write-Host ("[+] Built: " + $outZip) -ForegroundColor Green
Write-Host ""
if ($unsigned) {
    Write-Host "  NOTE: this is an UNSIGNED test build - do not send it to your friend." -ForegroundColor Yellow
    Write-Host "  Sign the add-on first (see README: 'Give it to a friend')." -ForegroundColor Yellow
} else {
    Write-Host "  Send 'DLEverything-Setup.zip' (or the .cmd inside it) to your friend." -ForegroundColor Cyan
    Write-Host "  They extract it, double-click DLEverything-Setup.cmd, and click 'Add' in Firefox." -ForegroundColor Cyan
    Write-Host ""
}
