<#
.SYNOPSIS
  Keeps the USB link between the phone and the backend on this PC alive. Leave it running in a terminal
  while you test the app over a cable; stop it with Ctrl-C.

.DESCRIPTION
  The debug app talks to http://127.0.0.1:8000 (mobile/env/.env.development). On the phone that address is
  the phone itself, so `adb reverse` forwards it to this PC. Android drops that forward whenever the cable
  is reseated, the phone sleeps, or adb restarts, and then every screen shows "Retry" until it is set up
  again. This checks every few seconds and puts it back as soon as it is missing.

  It only matters for testing over USB. A phone using the hosted backend (the staging build) needs none of it.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\keep-usb-link.ps1
#>
param(
  [int]$Port = 8000,
  [int]$EverySeconds = 3
)

$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
if (-not (Test-Path $adb)) {
  $found = Get-Command adb -ErrorAction SilentlyContinue
  if ($found) { $adb = $found.Source } else { Write-Error 'adb was not found. Install the Android SDK platform-tools.'; exit 1 }
}

Write-Host "Keeping 'adb reverse tcp:$Port tcp:$Port' alive (every ${EverySeconds}s). Ctrl-C to stop." -ForegroundColor Cyan
$wasLinked = $null

while ($true) {
  $devices = @(& $adb devices | Select-Object -Skip 1 | Where-Object { $_ -match "\sdevice$" })
  if ($devices.Count -eq 0) {
    if ($wasLinked -ne $false) { Write-Host "$(Get-Date -Format T)  No phone connected - waiting..." -ForegroundColor Yellow }
    $wasLinked = $false
  } else {
    $list = (& $adb reverse --list) -join "`n"
    if ($list -notmatch "tcp:$Port\s+tcp:$Port") {
      & $adb reverse "tcp:$Port" "tcp:$Port" | Out-Null
      Write-Host "$(Get-Date -Format T)  USB link was missing - restored." -ForegroundColor Green
    } elseif ($wasLinked -ne $true) {
      Write-Host "$(Get-Date -Format T)  USB link is up." -ForegroundColor Green
    }
    $wasLinked = $true
  }
  Start-Sleep -Seconds $EverySeconds
}
