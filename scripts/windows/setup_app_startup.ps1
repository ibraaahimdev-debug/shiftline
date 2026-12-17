param(
  [ValidateSet('Factory', 'Laptop')]
  [string]$Role,
  [string]$AppPath,
  [string]$ServerDirectory = (Join-Path $env:USERPROFILE 'Downloads\factory-server'),
  [switch]$Launch
)

$ErrorActionPreference = 'Stop'

function Test-FactoryServer {
  $request = [Net.WebRequest]::Create('http://127.0.0.1:8080/health')
  $request.Proxy = $null
  $request.Timeout = 1000
  $request.ReadWriteTimeout = 1000
  try {
    $response = $request.GetResponse()
    try {
      $reader = New-Object IO.StreamReader($response.GetResponseStream())
      return (($reader.ReadToEnd() | ConvertFrom-Json).status -eq 'ok')
    } finally {
      $response.Dispose()
    }
  } catch {
    return $false
  }
}

function Start-FactoryServer {
  if (Test-FactoryServer) { return }

  $serverExe = Join-Path $ServerDirectory 'ms_server.exe'
  $envFile = Join-Path $ServerDirectory '.env'
  if (!(Test-Path -LiteralPath $serverExe -PathType Leaf) -or
      !(Test-Path -LiteralPath $envFile -PathType Leaf)) {
    throw "The factory server folder needs ms_server.exe and its existing .env file: $ServerDirectory"
  }

  $logDir = Join-Path $env:LOCALAPPDATA 'MS Laboratories\Startup'
  $errorLog = Join-Path $logDir 'server-startup-error.log'
  $outputLog = Join-Path $logDir 'server-startup.log'
  $server = Start-Process -FilePath $serverExe -WorkingDirectory $ServerDirectory `
    -ArgumentList '--env .env' -WindowStyle Hidden -PassThru `
    -RedirectStandardError $errorLog -RedirectStandardOutput $outputLog
  try {
    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    do {
      if (Test-FactoryServer) { return }
      if ($server.HasExited) { break }
      Start-Sleep -Milliseconds 400
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "The factory server did not answer on port 8080. Check $errorLog"
  } finally {
    $server.Dispose()
  }
}

if ($Launch) {
  $mutex = New-Object Threading.Mutex($false, 'Local\MSLaboratoriesStartup')
  $hasLock = $false
  try {
    try {
      $hasLock = $mutex.WaitOne(0)
    } catch [Threading.AbandonedMutexException] {
      $hasLock = $true
    }
    if (!$hasLock) { return }

    try {
      Start-FactoryServer
    } catch {
      Add-Type -AssemblyName System.Windows.Forms
      [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, 'MS Laboratories')
    }

    $sessionId = (Get-Process -Id $PID).SessionId
    $running = Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($AppPath)) `
      -ErrorAction SilentlyContinue | Where-Object {
        $_.Path -ieq $AppPath -and $_.SessionId -eq $sessionId
      }
    if (!$running) {
      Start-Process -FilePath $AppPath -WorkingDirectory (Split-Path -Parent $AppPath)
    }
  } catch {
    Add-Type -AssemblyName System.Windows.Forms
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, 'MS Laboratories')
    exit 1
  } finally {
    if ($hasLock) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
  }
  return
}

try {
  if (!$Role) {
    switch (Read-Host 'Enter F for the factory PC or L for the laptop') {
      'F' { $Role = 'Factory' }
      'L' { $Role = 'Laptop' }
      default { throw 'Run setup again and enter F or L.' }
    }
  }

  if (!$AppPath) {
    Add-Type -AssemblyName System.Windows.Forms
    $picker = New-Object Windows.Forms.OpenFileDialog
    try {
      $picker.Title = 'Select the MS Laboratories app EXE (biometric_attendance.exe)'
      $picker.Filter = 'Windows applications (*.exe)|*.exe'
      if ($picker.ShowDialog() -ne [Windows.Forms.DialogResult]::OK) { return }
      $AppPath = $picker.FileName
    } finally {
      $picker.Dispose()
    }
  }
  $AppPath = (Get-Item -LiteralPath $AppPath).FullName
  if ([IO.Path]::GetExtension($AppPath) -ine '.exe' -or
      [IO.Path]::GetFileName($AppPath) -ieq 'ms_server.exe') {
    throw 'Select the MS Laboratories desktop app executable.'
  }

  $target = $AppPath
  $arguments = ''
  if ($Role -eq 'Factory') {
    $ServerDirectory = (Get-Item -LiteralPath $ServerDirectory).FullName
    foreach ($name in 'ms_server.exe', '.env') {
      if (!(Test-Path -LiteralPath (Join-Path $ServerDirectory $name) -PathType Leaf)) {
        throw "Missing $name in $ServerDirectory"
      }
    }
    $launcherDir = Join-Path $env:LOCALAPPDATA 'MS Laboratories\Startup'
    New-Item -ItemType Directory -Path $launcherDir -Force | Out-Null
    $launcher = Join-Path $launcherDir 'setup_app_startup.ps1'
    if ($PSCommandPath -ine $launcher) {
      Copy-Item -LiteralPath $PSCommandPath -Destination $launcher -Force
    }
    $target = Join-Path $PSHOME 'powershell.exe'
    $arguments = '-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -Launch -AppPath "{1}" -ServerDirectory "{2}"' -f $launcher, $AppPath, $ServerDirectory
  }

  $shell = New-Object -ComObject WScript.Shell
  $destinations = @([Environment]::GetFolderPath('Startup'))
  if ($Role -eq 'Factory') {
    $destinations += [Environment]::GetFolderPath('DesktopDirectory')
  }
  foreach ($destination in $destinations) {
    $shortcut = $shell.CreateShortcut((Join-Path $destination 'MS Laboratories.lnk'))
    $shortcut.TargetPath = $target
    $shortcut.Arguments = $arguments
    $shortcut.WorkingDirectory = Split-Path -Parent $AppPath
    $shortcut.IconLocation = "$AppPath,0"
    $shortcut.Save()
  }
  Write-Host 'MS Laboratories will open when this Windows user signs in.'
  if ($Role -eq 'Factory') {
    Write-Host 'Use the MS Laboratories desktop shortcut to start the factory server and open the app together.'
  }
} catch {
  [Console]::Error.WriteLine($_.Exception.Message)
  exit 1
}
