<#
.SYNOPSIS
  Shares the attendance server with your own devices through Tailscale.

.DESCRIPTION
  Run on the factory PC as Administrator (double-click SETUP_TAILSCALE.cmd).

    1. Installs Tailscale with winget if it is missing.
    2. Signs this PC in to your Tailscale account (a browser opens once).
    3. Turns on "unattended" mode, so Tailscale runs with nobody logged in,
       and sets the Tailscale service to start automatically and restart
       after a failure.
    4. Runs "tailscale serve" so https://<this-pc>.<your-tailnet>.ts.net
       reaches the server on 127.0.0.1:8080. Only devices signed in to YOUR
       Tailscale account can open it; it is not on the public internet.
    5. Prints the address to type into the laptop app.

  No router, domain or website settings are changed.
#>
param(
  [int]$LocalPort = 8080
)

$ErrorActionPreference = 'Stop'

function Write-Step($text) { Write-Host "==> $text" -ForegroundColor Cyan }
function Wait-Close {
  if ([Environment]::UserInteractive -and -not ([Environment]::GetCommandLineArgs() -contains '-NonInteractive')) {
    Write-Host ''
    Read-Host 'Press Enter to close this window' | Out-Null
  }
}
function Fail($text, $next) {
  Write-Host ''
  Write-Host "ERROR: $text" -ForegroundColor Red
  if ($next) { Write-Host "Next step: $next" -ForegroundColor Yellow }
  Wait-Close
  exit 1
}
trap { Fail "$_" 'Fix the problem above, then run SETUP_TAILSCALE.cmd again.' }

# Runs tailscale and returns its output as text. Windows PowerShell treats
# normal messages on stderr as errors, so they are collected instead.
function Invoke-Tailscale([string[]]$arguments) {
  $previous = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    return (@(& $script:tailscale @arguments 2>&1 | ForEach-Object { "$_" }) -join "`n")
  } finally { $ErrorActionPreference = $previous }
}

# Runs tailscale with its output shown live (it may print a sign-in link
# and wait for you).
function Start-TailscaleInteractive([string[]]$arguments) {
  $previous = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    & $script:tailscale @arguments 2>&1 | ForEach-Object { "$_" } | Out-Host
    return $LASTEXITCODE
  } finally { $ErrorActionPreference = $previous }
}

function Get-TailscaleStatus {
  $json = Invoke-Tailscale @('status', '--json')
  try { return $json | ConvertFrom-Json } catch { return $null }
}

# --- Administrator check -----------------------------------------------------
$principal = New-Object Security.Principal.WindowsPrincipal(
  [Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Fail 'This script must run as Administrator.' `
    'Double-click SETUP_TAILSCALE.cmd (it asks for administrator rights).'
}

# --- The attendance server must be running first --------------------------------
try {
  $health = Invoke-RestMethod -Uri "http://127.0.0.1:$LocalPort/health" -TimeoutSec 5
  if ($health.status -ne 'ok') { throw 'not ok' }
} catch {
  Fail "The attendance server does not answer on http://127.0.0.1:$LocalPort/health." `
    'Install it first: double-click INSTALL.cmd in this folder, then run SETUP_TAILSCALE.cmd again.'
}

# --- Install Tailscale -----------------------------------------------------------
function Find-Tailscale {
  $cmd = Get-Command tailscale -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $path = "$env:ProgramFiles\Tailscale\tailscale.exe"
  if (Test-Path $path) { return $path }
  return $null
}

$tailscale = Find-Tailscale
if (-not $tailscale) {
  Write-Step 'Installing Tailscale with winget'
  if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Fail 'winget is not available on this PC.' `
      'Install Tailscale from https://tailscale.com/download/windows, then run SETUP_TAILSCALE.cmd again.'
  }
  winget install --id Tailscale.Tailscale -e --accept-source-agreements --accept-package-agreements --silent | Out-Host
  $tailscale = Find-Tailscale
  if (-not $tailscale) {
    Fail 'Tailscale could not be installed.' `
      'Install it from https://tailscale.com/download/windows, then run SETUP_TAILSCALE.cmd again.'
  }
  Start-Sleep -Seconds 5
}

# --- Service: automatic start, restart on failure --------------------------------
Write-Step 'Setting the Tailscale service to start automatically'
& sc.exe config Tailscale start= auto | Out-Null
& sc.exe failure Tailscale reset= 86400 actions= restart/5000/restart/5000/restart/5000 | Out-Null
if ((Get-Service Tailscale).Status -ne 'Running') {
  Start-Service Tailscale
  Start-Sleep -Seconds 5
}

# --- Sign in ---------------------------------------------------------------------
$status = Get-TailscaleStatus
if (-not $status -or $status.BackendState -ne 'Running') {
  Write-Host ''
  Write-Host 'Sign this PC in to Tailscale.' -ForegroundColor Yellow
  Write-Host 'A browser opens (or a link appears below). Sign in with the SAME account'
  Write-Host 'you will use on your laptop (for example your Google account).'
  Write-Host ''
  Start-TailscaleInteractive @('up') | Out-Null
  for ($i = 0; $i -lt 60; $i++) {
    $status = Get-TailscaleStatus
    if ($status -and $status.BackendState -eq 'Running') { break }
    Start-Sleep -Seconds 2
  }
  if (-not $status -or $status.BackendState -ne 'Running') {
    Fail 'This PC is not signed in to Tailscale.' `
      'Click the Tailscale icon near the clock, choose Log in, then run SETUP_TAILSCALE.cmd again.'
  }
}
Write-Host "Signed in as $($status.Self.HostName)."

Write-Step 'Keeping Tailscale running when nobody is logged in (unattended mode)'
$out = Invoke-Tailscale @('set', '--unattended=true')
if ($LASTEXITCODE -ne 0) {
  Write-Host "Warning: could not turn on unattended mode: $out" -ForegroundColor Yellow
  Write-Host 'Turn it on by hand: Tailscale icon near the clock > Preferences > Run unattended.' -ForegroundColor Yellow
}

# --- Share the server inside your tailnet -------------------------------------------
Write-Step "Sharing http://127.0.0.1:$LocalPort with your Tailscale devices"
Write-Host '(If a link appears asking to enable HTTPS or Serve, open it, click Enable, and wait here.)'
$code = Start-TailscaleInteractive @('serve', '--bg', "$LocalPort")
if ($code -ne 0) {
  Fail 'tailscale serve did not start.' `
    'In https://login.tailscale.com/admin/dns turn on MagicDNS and HTTPS Certificates, then run SETUP_TAILSCALE.cmd again.'
}

$status = Get-TailscaleStatus
$name = "$($status.Self.DNSName)".TrimEnd('.')
if (-not $name) {
  Fail 'Could not read this PC''s Tailscale name.' `
    'In https://login.tailscale.com/admin/dns turn on MagicDNS, then run SETUP_TAILSCALE.cmd again.'
}
$url = "https://$name"

# --- Check -------------------------------------------------------------------------
$reachable = $false
for ($i = 0; $i -lt 10 -and -not $reachable; $i++) {
  try {
    # The first request can take a few seconds while the certificate is issued.
    $check = Invoke-RestMethod -Uri "$url/health" -TimeoutSec 20
    $reachable = $check.status -eq 'ok'
  } catch { Start-Sleep -Seconds 3 }
}

$line = '#' * ($url.Length + 8)
Write-Host ''
Write-Host $line -ForegroundColor Green
Write-Host "#   $(' ' * $url.Length)   #" -ForegroundColor Green
Write-Host "#   $url   #" -ForegroundColor Green
Write-Host "#   $(' ' * $url.Length)   #" -ForegroundColor Green
Write-Host $line -ForegroundColor Green
Write-Host ''
if ($reachable) {
  Write-Host 'Tailscale is set up: the server answers at the address above.' -ForegroundColor Green
} else {
  Write-Host 'Tailscale is set up, but this PC could not open the address yet.' -ForegroundColor Yellow
  Write-Host "Try $url/health from the laptop (with Tailscale on) in a few minutes." -ForegroundColor Yellow
}
Write-Host ''
Write-Host 'Two last steps:' -ForegroundColor Yellow
Write-Host ' 1. Open https://login.tailscale.com/admin/machines, click ... next to this PC,'
Write-Host '    choose "Disable key expiry" (otherwise it disconnects after 180 days).'
Write-Host ' 2. On the laptop: install Tailscale, sign in with the same account, then in the'
Write-Host "    app open Settings > Server connection > Connect and enter $url"
Wait-Close
