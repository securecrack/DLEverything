#Requires -Version 5.1
<#
    Unregisters the DLEverything native messaging host.
    Optionally remove the .venv folder afterwards if you delete the project.
#>
$HostDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$regKey  = 'HKCU:\Software\Mozilla\NativeMessagingHosts\ytdl_native'
$manifest = Join-Path $HostDir 'ytdl_native.json'
$log = Join-Path $HostDir 'host-error.log'

if (Test-Path $regKey) {
    Remove-Item -Path $regKey -Recurse -Force
    Write-Host "Removed registry key: $regKey" -ForegroundColor Green
} else {
    Write-Host "Registry key not present: $regKey"
}

foreach ($f in @($manifest, $log)) {
    if (Test-Path $f) { Remove-Item -Path $f -Force }
}

Write-Host 'Uninstalled. The .venv folder was left in place; delete it manually if you want.'
