<#
.SYNOPSIS
  Installs or updates the MS Laboratories server as a Windows service.

.DESCRIPTION
  Run on the factory PC as Administrator, from the factory-server folder made
  by build_server_package.ps1:

    1. Copies ms_server.exe and the web app to C:\MSLaboratories\server
       (your .env and data folder are kept when updating).
    2. Creates .env from .env.example and asks for the admin password the
       first time.
    3. Installs NSSM (winget) and registers the service "MSLabServer":
       automatic start, restart 5 seconds after any crash.
    4. Starts it and checks http://127.0.0.1:8080/health.

  Running it again updates the server to the new version.

.EXAMPLE
  .\install_server.ps1
#>
param(
  [string]$InstallDir = 'C:\MSLaboratories\server',
  [string]$ServiceName = 'MSLabServer'
)

$ErrorActionPreference = 'Stop'

function Write-Step($text) { Write-Host "==> $text" -ForegroundColor Cyan }
function Wait-Close {
  # Keep the window open when started by double-clicking INSTALL.cmd.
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
trap { Fail "$_" 'Fix the problem above, then run INSTALL.cmd again.' }

# --- Administrator check -----------------------------------------------------
$principal = New-Object Security.Principal.WindowsPrincipal(
  [Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Fail 'This script must run as Administrator.' `
    'Double-click INSTALL.cmd (it asks for administrator rights), or run this script from PowerShell opened with "Run as administrator".'
}

$source = $PSScriptRoot
$exe = Join-Path $source 'ms_server.exe'
if (-not (Test-Path $exe)) {
  Fail "ms_server.exe was not found next to this script ($source)." `
    'Run build_server_package.ps1 on the development PC and copy the whole factory-server folder.'
}

# --- Stop the running service before replacing files --------------------------
$existing = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
if ($existing -and $existing.Status -ne 'Stopped') {
  Write-Step "Stopping $ServiceName"
  Stop-Service -Name $ServiceName -Force
  (Get-Service $ServiceName).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(30))
}

# --- Copy files ---------------------------------------------------------------
Write-Step "Copying files to $InstallDir"
New-Item -ItemType Directory -Force $InstallDir | Out-Null
New-Item -ItemType Directory -Force (Join-Path $InstallDir 'logs') | Out-Null
Copy-Item $exe $InstallDir -Force
Copy-Item (Join-Path $source '.env.example') $InstallDir -Force
$webSource = Join-Path $source 'web'
$webTarget = Join-Path $InstallDir 'web'
if (Test-Path $webSource) {
  if (Test-Path $webTarget) { Remove-Item $webTarget -Recurse -Force }
  Copy-Item $webSource $webTarget -Recurse
}

# Only Administrators and the service (SYSTEM) may read .env and the data.
& icacls $InstallDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null

# --- Settings and admin password ----------------------------------------------
$envFile = Join-Path $InstallDir '.env'
if (-not (Test-Path $envFile) -and (Test-Path (Join-Path $source '.env'))) {
  Write-Step 'Using the .env (and password) made next to this script'
  Copy-Item (Join-Path $source '.env') $envFile
}
if (-not (Test-Path $envFile)) {
  Write-Step 'Creating .env from .env.example'
  Copy-Item (Join-Path $InstallDir '.env.example') $envFile
}
$hashLine = Select-String -Path $envFile -Pattern '^\s*ADMIN_PASSWORD_HASH\s*=\s*\S' -Quiet
if (-not $hashLine) {
  Write-Host ''
  Write-Host 'Choose the admin password for the attendance server.' -ForegroundColor Yellow
  Write-Host 'Every computer signs in with it. Use at least 10 characters and keep it safe.'
  Push-Location $InstallDir
  try { & (Join-Path $InstallDir 'ms_server.exe') set-password } finally { Pop-Location }
  if ($LASTEXITCODE -ne 0) { Fail 'The password was not set.' 'Run this script again.' }
}

$port = 8080
$portLine = Select-String -Path $envFile -Pattern '^\s*PORT\s*=\s*(\d+)' | Select-Object -First 1
if ($portLine) { $port = [int]$portLine.Matches[0].Groups[1].Value }

# --- NSSM ---------------------------------------------------------------------
function Find-Nssm {
  $cmd = Get-Command nssm -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  $roots = @(
    "$env:ProgramFiles\nssm",
    "$env:LOCALAPPDATA\Microsoft\WinGet\Packages",
    "$env:ProgramFiles\WinGet\Packages",
    "$env:LOCALAPPDATA\Microsoft\WinGet\Links"
  )
  foreach ($r in $roots) {
    if (Test-Path $r) {
      $found = Get-ChildItem $r -Recurse -Filter nssm.exe -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match 'win64|Links|nssm\\nssm.exe' } |
        Select-Object -First 1
      if ($found) { return $found.FullName }
    }
  }
  return $null
}

$nssm = Find-Nssm
if (-not $nssm) {
  Write-Step 'Installing NSSM (service manager) with winget'
  if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Fail 'winget is not available on this PC.' `
      'Install "App Installer" from the Microsoft Store, or download nssm.exe (win64) into C:\Program Files\nssm, then run this script again.'
  }
  winget install --id NSSM.NSSM -e --accept-source-agreements --accept-package-agreements --silent | Out-Host
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
    [Environment]::GetEnvironmentVariable('Path', 'User')
  $nssm = Find-Nssm
  if (-not $nssm) {
    Fail 'NSSM could not be installed.' `
      'Download nssm.exe (win64) from nssm.cc into C:\Program Files\nssm, then run this script again.'
  }
}
# Keep a copy next to the server so the service never depends on winget's folder.
$nssmLocal = Join-Path $InstallDir 'nssm.exe'
if ($nssm -ne $nssmLocal) { Copy-Item $nssm $nssmLocal -Force }
$nssm = $nssmLocal

# --- Register the service -------------------------------------------------------
$serverExe = Join-Path $InstallDir 'ms_server.exe'
if (-not (Get-Service -Name $ServiceName -ErrorAction SilentlyContinue)) {
  Write-Step "Registering service $ServiceName"
  & $nssm install $ServiceName $serverExe | Out-Null
} else {
  Write-Step "Updating service $ServiceName"
  & $nssm set $ServiceName Application $serverExe | Out-Null
}
& $nssm set $ServiceName AppDirectory $InstallDir | Out-Null
& $nssm set $ServiceName DisplayName 'MS Laboratories attendance server' | Out-Null
& $nssm set $ServiceName Description 'Holds attendance data and serves the app API on 127.0.0.1.' | Out-Null
& $nssm set $ServiceName Start SERVICE_AUTO_START | Out-Null
& $nssm set $ServiceName AppExit Default Restart | Out-Null
& $nssm set $ServiceName AppRestartDelay 5000 | Out-Null
& $nssm set $ServiceName AppStdout (Join-Path $InstallDir 'logs\server.log') | Out-Null
& $nssm set $ServiceName AppStderr (Join-Path $InstallDir 'logs\server.log') | Out-Null
& $nssm set $ServiceName AppRotateFiles 1 | Out-Null
& $nssm set $ServiceName AppRotateBytes 5242880 | Out-Null
& sc.exe failure $ServiceName reset= 86400 actions= restart/5000/restart/5000/restart/5000 | Out-Null

# --- Start and check ----------------------------------------------------------
Write-Step "Starting $ServiceName"
Start-Service -Name $ServiceName
$healthy = $false
for ($i = 0; $i -lt 20; $i++) {
  Start-Sleep -Seconds 1
  try {
    $health = Invoke-RestMethod -Uri "http://127.0.0.1:$port/health" -TimeoutSec 3
    if ($health.status -eq 'ok') { $healthy = $true; break }
  } catch { }
}

$status = (Get-Service -Name $ServiceName).Status
Write-Host ''
if ($healthy -and $status -eq 'Running') {
  Write-Host "Server installed: service $ServiceName is Running and http://127.0.0.1:$port/health answers." -ForegroundColor Green
  Write-Host "Data folder: $(Join-Path $InstallDir 'data')"
  Write-Host 'Next: in the attendance app on this PC open Settings > Server connection,'
  Write-Host "      connect to http://127.0.0.1:$port and copy this PC's data to the server."
  Wait-Close
} else {
  Fail "The service is $status but http://127.0.0.1:$port/health does not answer." `
    "Open $(Join-Path $InstallDir 'logs\server.log') to see why, fix it, then run this script again."
}
