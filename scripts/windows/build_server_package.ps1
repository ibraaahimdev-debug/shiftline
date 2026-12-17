<#
.SYNOPSIS
  Builds the factory server package on the development PC.

.DESCRIPTION
  Creates dist\factory-server with:
    ms_server.exe        the server (no Dart or Flutter needed on the factory PC)
    web\                 the attendance app for browsers (skip with -SkipWeb)
    .env.example         settings template
    install_server.ps1   run this on the factory PC as Administrator

  Your own server\.env is never copied into the package.

.EXAMPLE
  .\scripts\windows\build_server_package.ps1
#>
param(
  [switch]$SkipWeb
)

$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..\..')
$out = Join-Path $root 'dist\factory-server'

function Write-Step($text) { Write-Host "==> $text" -ForegroundColor Cyan }

if (-not (Get-Command dart -ErrorAction SilentlyContinue)) {
  Write-Host 'Dart/Flutter is not installed on this PC. Build the package on the development PC.' -ForegroundColor Red
  exit 1
}

Write-Step "Preparing $out"
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
New-Item -ItemType Directory -Force $out | Out-Null

Write-Step 'Compiling the server'
Push-Location (Join-Path $root 'server')
try {
  dart pub get | Out-Null
  dart compile exe bin\server.dart -o (Join-Path $out 'ms_server.exe')
  if ($LASTEXITCODE -ne 0) { throw 'Compiling the server failed.' }
} finally { Pop-Location }

if (-not $SkipWeb) {
  Write-Step 'Building the web app'
  Push-Location $root
  try {
    flutter build web --release
    if ($LASTEXITCODE -ne 0) { throw 'flutter build web failed (use -SkipWeb to leave it out).' }
    Copy-Item (Join-Path $root 'build\web') (Join-Path $out 'web') -Recurse
  } finally { Pop-Location }
}

Copy-Item (Join-Path $root 'server\.env.example') $out
Copy-Item (Join-Path $PSScriptRoot 'install_server.ps1') $out
foreach ($name in 'FACTORY_SERVER.md', 'REMOTE_ACCESS.md') {
  Copy-Item (Join-Path (Join-Path $root 'docs') $name) $out
}
foreach ($name in 'INSTALL.cmd', 'setup_tailscale.ps1', 'SETUP_TAILSCALE.cmd',
                  'setup_app_startup.ps1', 'SETUP_APP_STARTUP.cmd') {
  Copy-Item (Join-Path $PSScriptRoot $name) $out
}

Write-Host ''
Write-Host "Package ready: $out" -ForegroundColor Green
Write-Host 'Copy the whole factory-server folder to the factory PC (USB stick is fine),'
Write-Host 'then double-click INSTALL.cmd there and click Yes when Windows asks.'
