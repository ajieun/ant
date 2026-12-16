<#
==============================================================================
 deploy-windows.ps1
 Deploy on Windows: WSL2 + Docker (docker engine inside WSL, or Docker Desktop
 with WSL integration). Brings up Redroid (Android) + the web console.

 Design notes (why it looks a bit unusual):
  - ASCII-only, so Windows PowerShell 5.1 reads it correctly (a UTF-8-no-BOM
    file with Chinese text caused parse errors).
  - Every bash command/script is base64-encoded and decoded inside WSL before
    execution. This avoids the PowerShell -> wsl.exe argument encoding bug that
    mangles non-ASCII (Chinese) paths. Path results are base64 round-tripped
    back too.

 Usage (run from the repo root, in PowerShell):
   powershell -ExecutionPolicy Bypass -File deploy-windows.ps1
   powershell -ExecutionPolicy Bypass -File deploy-windows.ps1 -Distro Ubuntu-22.04
   powershell -ExecutionPolicy Bypass -File deploy-windows.ps1 -RepoWslPath /home/you/alipay-auto

 Options:
   -Distro <name>        WSL distro (auto-detect Ubuntu if omitted)
   -RepoWslPath <path>   repo path inside WSL (auto-detected via wslpath if omitted)
   -SkipPrepare          skip binderfs prepare step
   -SkipKernelCheck      continue even if WSL kernel lacks binder (Redroid will fail)
==============================================================================
#>
param(
  [string]$Distro = "",
  [string]$RepoWslPath = "",
  [switch]$SkipPrepare,
  [switch]$SkipKernelCheck
)

$ErrorActionPreference = "Continue"

function Say($m)  { Write-Host $m -ForegroundColor Cyan }
function Ok($m)   { Write-Host $m -ForegroundColor Green }
function Warn($m) { Write-Host $m -ForegroundColor Yellow }
function Err($m)  { Write-Host $m -ForegroundColor Red }

function ToB64([string]$s)   { return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) }
function FromB64([string]$b) {
  $b = ("" + $b) -replace "`r", '' -replace "`n", ''
  $b = $b.Trim()
  if ([string]::IsNullOrEmpty($b)) { return "" }
  try { return ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b))).Trim() } catch { return "" }
}
# strip NULs (wsl -l -q is UTF-16) and CR, trim
function Clean([object]$v) {
  $s = if ($null -eq $v) { "" } elseif ($v -is [array]) { ($v -join "`n") } else { [string]$v }
  return (((($s -replace [char]0, '') -replace "`r", '')).Trim())
}
# bash single-quote a path
function BashQ([string]$s) { return "'" + ($s -replace "'", "'\''") + "'" }

# Run a bash script inside WSL, stream output, return exit code.
function Wsl-Exec([string]$script, [switch]$Root) {
  $wrapper = "echo " + (ToB64 $script) + " | base64 -d | bash"
  if ($Root) { & wsl.exe -d $Distro -u root -e bash -c $wrapper 2>&1 | ForEach-Object { Write-Host $_ } }
  else       { & wsl.exe -d $Distro -e bash -c $wrapper 2>&1 | ForEach-Object { Write-Host $_ } }
  return $LASTEXITCODE
}

# Run a bash script inside WSL, return its stdout as UTF-8 text (base64 round-trip).
function Wsl-Output([string]$script, [switch]$Root) {
  $wrapper = "echo " + (ToB64 $script) + " | base64 -d | bash | base64 -w0"
  if ($Root) { $b = & wsl.exe -d $Distro -u root -e bash -c $wrapper 2>$null }
  else       { $b = & wsl.exe -d $Distro -e bash -c $wrapper 2>$null }
  return (FromB64 (Clean $b))
}

# ---------------------------------------------------------------------------
Say "== [1/6] Check WSL =="
$rawList = & wsl.exe -l -q 2>$null
$names = @( (Clean $rawList) -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" } )
if (-not $Distro) {
  $Distro = @($names | Where-Object { $_ -match 'Ubuntu' })[0]
  if (-not $Distro -and $names.Count -gt 0) { $Distro = $names[0] }
}
if (-not $Distro) {
  Err "No WSL distro found. Install one first:  wsl --install -d Ubuntu"
  exit 1
}
Ok ("Distro: " + $Distro)

# ---------------------------------------------------------------------------
Say "== [2/6] Locate repo =="
if (-not $RepoWslPath) {
  $winRepo = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
  $RepoWslPath = Wsl-Output ("wslpath -a " + (BashQ $winRepo))
}
if (-not $RepoWslPath) {
  Err "Cannot map the Windows path to a WSL path. Pass -RepoWslPath <path>."
  exit 1
}
$repoQ = BashQ $RepoWslPath
$chk = Wsl-Output ("if [ -d " + $repoQ + " ]; then echo OK; else echo NO; fi")
if ($chk -notmatch 'OK') {
  Warn ("Repo not found in WSL: " + $RepoWslPath)
  Warn "Diagnostics:"
  $dg = @'
echo "### /mnt"; ls -la /mnt 2>&1;
echo "### wsl.conf"; cat /etc/wsl.conf 2>/dev/null || echo "(none)";
echo "### parent"; ls -la "$(dirname __REPO__)" 2>&1 | head -40;
echo "### target"; ls -ld __REPO__ 2>&1;
'@
  $dg = $dg.Replace("__REPO__", $repoQ)
  Write-Host (Wsl-Output $dg)
  Err "How to fix:"
  Err " * If /mnt/c is missing above: WSL automount is off. Set /etc/wsl.conf [automount] enabled=true root=/mnt/ then: wsl --shutdown"
  Err " * Otherwise put the repo inside WSL and pass it: -RepoWslPath /home/<user>/alipay-auto"
  exit 1
}
Ok ("Repo (WSL): " + $RepoWslPath)

# ---------------------------------------------------------------------------
Say "== [3/6] Check Docker in WSL =="
$dv = Wsl-Output ("if docker info >/dev/null 2>&1; then docker version --format '{{.Server.Version}}'; else echo NODOCKER; fi")
if ($dv -match 'NODOCKER' -or $dv -eq '') {
  Err "Docker is not usable inside WSL."
  Err "Start it:        sudo service docker start   (or: sudo systemctl start docker)"
  Err "If permission:   sudo usermod -aG docker `$USER    then close and reopen WSL"
  exit 1
}
Ok ("Docker Server: " + $dv)

# ---------------------------------------------------------------------------
Say "== [4/6] Check WSL kernel binder =="
$binder = Wsl-Output ("if grep -qw binder /proc/filesystems; then echo YES; else echo NO; fi")
if ($binder -notmatch 'YES') {
  # Some WSL kernels ship binder_linux as a loadable module -> try modprobe first
  Warn "Binder not present yet; trying 'modprobe binder_linux' ..."
  $binder = Wsl-Output -Root ("modprobe binder_linux devices=binder,hwbinder,vndbinder 2>/dev/null || true; if grep -qw binder /proc/filesystems; then echo YES; else echo NO; fi")
}
if ($binder -notmatch 'YES') {
  if ($SkipKernelCheck) {
    Warn "WSL kernel has no binder (continuing due to -SkipKernelCheck). Redroid will likely fail."
  } else {
    Err "WSL kernel does not support binder -> Redroid cannot start."
    Write-Host ""
    Write-Host "One-time fix (run inside the WSL/Ubuntu terminal):" -ForegroundColor Yellow
    Write-Host ("   cd " + $repoQ + " && bash windows/build-wsl-kernel.sh")
    Write-Host "   then edit %UserProfile%\.wslconfig :  [wsl2]  kernel=C:\Users\<you>\wsl-kernel\bzImage"
    Write-Host "   then run in PowerShell:  wsl --shutdown   and re-run this script"
    exit 1
  }
} else {
  Ok "Binder OK"
}

# ---------------------------------------------------------------------------
if (-not $SkipPrepare) {
  Say "== [5/6] Prepare binderfs (root) =="
  $rc = Wsl-Exec ("cd " + $repoQ + " && bash windows/prepare-wsl.sh") -Root
  if ($rc -ne 0) { Err "prepare-wsl.sh failed. See output above."; exit 1 }
} else {
  Warn "Skip prepare step (-SkipPrepare)."
}

# ---------------------------------------------------------------------------
Say "== [6/6] Deploy (init config, build console, start redroid) =="
$rc = Wsl-Exec ("cd " + $repoQ + " && bash scripts/00-init-config.sh")
$rc = Wsl-Exec ("cd " + $repoQ + " && bash scripts/02-deploy-redroid.sh")
if ($rc -ne 0) { Err "Deploy failed. See output above."; exit 1 }

# ---------------------------------------------------------------------------
Say "== Waiting for console =="
$url = "http://localhost:8080"
$okFlag = $false
for ($i = 0; $i -lt 90; $i++) {
  $h = Wsl-Output ("curl -s -m 3 " + $url + "/api/health 2>/dev/null || true")
  if ($h -match '"ok"') { $okFlag = $true; break }
  Start-Sleep -Seconds 2
}
if ($okFlag) { Ok ("Console ready: " + $url) }
else { Warn ("Console not ready yet. Open later: " + $url + "   (logs: docker logs -f alipay-panel)") }
try { Start-Process $url } catch { Warn ("Open manually in browser: " + $url) }

Write-Host ""
Ok "Done."
Write-Host ("  Console : " + $url)
Write-Host  "  Restart : open your Ubuntu WSL terminal and run:  cd <repo> && docker compose up -d"
Write-Host  "  Logs    : docker logs -f alipay-panel"
