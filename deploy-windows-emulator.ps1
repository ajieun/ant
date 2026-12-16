<#
==============================================================================
 deploy-windows-emulator.ps1
 Windows: run the web control panel against a LOCAL Android emulator (no Docker).
 The panel drives the emulator over adb (install Alipay / AutoJs6, run tasks,
 screenshot, schedule).

 Prereq:
   - A Windows Android emulator installed & running, with ADB debugging enabled:
       LDPlayer / MuMu Player / BlueStacks / Google AVD ...
   - adb (Android platform-tools) available. Either on PATH, or passed via -AdbPath,
     or the panel auto-finds a common emulator adb.exe.
   - Python 3 (with "Add to PATH"). The launcher creates a venv and installs deps.

 Usage (repo root, PowerShell):
   powershell -ExecutionPolicy Bypass -File deploy-windows-emulator.ps1
   powershell -ExecutionPolicy Bypass -File deploy-windows-emulator.ps1 -Port 8080 -AdbSerial 127.0.0.1:5555
   powershell -ExecutionPolicy Bypass -File deploy-windows-emulator.ps1 -AdbPath "C:\LDPlayer\LDPlayer9\adb.exe"

 Keep the window open; Ctrl+C (or close it) stops the panel.
==============================================================================
#>
param(
  [int]$Port = 8080,
  [string]$AdbSerial = "",
  [string]$AdbPath = "",
  [string]$RepoPath = ""
)

$ErrorActionPreference = "Continue"
function Info($m) { Write-Host $m -ForegroundColor Cyan }
function Ok($m)   { Write-Host $m -ForegroundColor Green }
function Warn($m) { Write-Host $m -ForegroundColor Yellow }
function Err($m)  { Write-Host $m -ForegroundColor Red }

$repo = if ($RepoPath) { $RepoPath } elseif ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
Info ("Repo: " + $repo)

# ---------------------------------------------------------------- Python ----
$py = Get-Command python -ErrorAction SilentlyContinue
if (-not $py) { $py = Get-Command py -ErrorAction SilentlyContinue }
if (-not $py) {
  Err "Python not found. Install Python 3 from python.org (tick 'Add python.exe to PATH'), then rerun."
  exit 1
}
Info ("Python: " + $py.Source)

# ------------------------------------------------------------------- adb ----
$adb = $null
if ($AdbPath -and (Test-Path $AdbPath)) { $adb = $AdbPath }
if (-not $adb) { $c = Get-Command adb -ErrorAction SilentlyContinue; if ($c) { $adb = $c.Source } }
if (-not $adb) {
  $cands = @(
    "$env:USERPROFILE\platform-tools\adb.exe",
    "$env:USERPROFILE\scrcpy\adb.exe",
    "$env:LOCALAPPDATA\Programs\scrcpy\adb.exe",
    "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe",
    "C:\LDPlayer\LDPlayer9\adb.exe",
    "C:\LDPlayer\LDPlayer4.0\adb.exe",
    "C:\Program Files\Netease\MuMuPlayer-12.0\shell\adb.exe",
    "C:\Program Files\Netease\MuMu Player 12\shell\adb.exe",
    "C:\Program Files\BlueStacks_nxt\HD-Adb.exe",
    "C:\Program Files\BlueStacks\HD-Adb.exe",
    "C:\Program Files (x86)\Nox\bin\adb.exe",
    "C:\Program Files\Microvirt\MEmu\adb.exe"
  )
  foreach ($p in $cands) { if (Test-Path $p) { $adb = $p; break } }
}
if (-not $adb) {
  Info "adb not in PATH / common paths - searching a few folders (may take ~10s) ..."
  $roots = @("$env:ProgramFiles", "${env:ProgramFiles(x86)}", "$env:LOCALAPPDATA", "$env:USERPROFILE")
  foreach ($r in $roots) {
    if (-not (Test-Path $r)) { continue }
    $hit = Get-ChildItem -Path $r -Recurse -Depth 3 -Filter "adb.exe" -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($hit) { $adb = $hit.FullName; break }
  }
}
if ($adb) {
  Info ("adb: " + $adb)
  $env:ADB_BIN = $adb
} else {
  Err "adb.exe not found."
  Err "Easiest fix: download official platform-tools (run this in PowerShell):"
  Err '  $z="$env:USERPROFILE\platform-tools.zip"; Invoke-WebRequest "https://dl.google.com/android/repository/platform-tools-latest-windows.zip" -OutFile $z; Expand-Archive $z -DestinationPath $env:USERPROFILE -Force'
  Err '  then rerun:  powershell -ExecutionPolicy Bypass -File deploy-windows-emulator.ps1 -AdbPath "$env:USERPROFILE\platform-tools\adb.exe"'
  exit 1
}

# --------------------------------------------------------- venv + deps ------
$venv = Join-Path $repo ".venv"
$vpy  = Join-Path $venv "Scripts\python.exe"
if (-not (Test-Path $vpy)) {
  Info "Creating Python venv ..."
  & $py.Source -m venv $venv
}
Info "Installing panel dependencies ..."
& $vpy -m pip install --quiet --disable-pip-version-check -r (Join-Path $repo "panel\requirements.txt")
if ($LASTEXITCODE -ne 0) { Err "pip install failed."; exit 1 }

# ------------------------------------------------------- panel env ----------
$env:PANEL_BACKEND = "emulator"
$env:PROJECT_DIR   = $repo
$env:PANEL_PORT    = "$Port"
if ($AdbSerial) { $env:ADB_TARGET = $AdbSerial }
if (-not $env:TZ) { $env:TZ = "Asia/Shanghai" }

# --------------------------------------------------- show adb devices -------
if ($adb) {
  Info "Current adb devices (should list your emulator as 'device'):"
  & $adb devices
}

Write-Host ""
Ok ("Control panel will open at http://localhost:" + $Port)
Write-Host "  Keep this window open. Ctrl+C / close window stops the panel."
Write-Host "  In the panel: wait Android ready -> Install Alipay -> login (Screenshot to scan) -> Install AutoJs6 -> Run -> Schedule."
Write-Host ""

# open browser a few seconds later (server starts below, blocking this window)
Start-Process powershell -WindowStyle Hidden -ArgumentList "-NoProfile", "-Command", ("Start-Sleep -Seconds 3; Start-Process 'http://localhost:" + $Port + "'")

# run panel in THIS window (blocking) so you see logs and can Ctrl+C
& $vpy (Join-Path $repo "panel\app.py")
