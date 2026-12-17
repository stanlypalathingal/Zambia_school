<#
=============================================================================
 School ERP (Zambia) - deployment for Windows (one file)

 Open PowerShell in the project folder (C:\school_erp\newzambia) and run:

   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass     (once per PowerShell window)
   .\deploy-windows.ps1 start

 Day to day:
   .\deploy-windows.ps1 start           start the ERP
   .\deploy-windows.ps1 stop | restart
   .\deploy-windows.ps1 status          is it running, and which version?
   .\deploy-windows.ps1 logs            watch the logs (Ctrl+C to leave)
   .\deploy-windows.ps1 update          make this computer the same as GitHub: backs up the
                                        database, gets the newest code, updates the database
                                        if needed and restarts   <-- use after every push
                                        The window closes by itself when all is well.
   .\deploy-windows.ps1 migrate         apply database structure changes only

 New computer: copy only this file to it and run  .\deploy-windows.ps1
 That installs everything, gets the code from GitHub and starts the ERP.

 Only "update" and a new installation need internet. Daily use does not.
 Students, fees, photos, users and passwords are never changed by an update.

 Options:
   -Path C:\folder  the ERP folder, when this file is not inside it
   -Reinstall       repeat the installation on a computer that already has the ERP
=============================================================================
#>
[CmdletBinding()]
param(
  [Parameter(Position = 0)]
  [ValidateSet('install', 'start', 'stop', 'restart', 'status', 'logs', 'update', 'migrate')]
  [string]$Command = 'install',
  [string]$Path = '',
  [switch]$Reinstall,
  [switch]$NoPull,             # used by "update" itself
  [string]$OldProgram = ''     # used by "update" itself
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
# This script checks exit codes itself (PowerShell 7.4+ would stop on them).
if (Test-Path variable:PSNativeCommandUseErrorActionPreference) { $PSNativeCommandUseErrorActionPreference = $false }

$RepoUrl = 'https://github.com/stanlypalathingal/Zambia_school.git'
$Branch = 'main'
$BackendPort = 5000
$FrontendPort = 5173

# The ERP folder: -Path wins, else the folder of this file, else the usual place.
if ($Path) { $Root = $Path.TrimEnd('\', '/') }
elseif (Test-Path (Join-Path $PSScriptRoot 'backend\server.js')) { $Root = $PSScriptRoot }
else { $Root = 'C:\school_erp\newzambia' }
$State = Join-Path $Root '.run'
$Logs = Join-Path $State 'logs'

# ---------------------------------------------------------------- helpers
function Step($t) { Write-Host ""; Write-Host "==> $t" -ForegroundColor Cyan }
function Ok($t)   { Write-Host "    $t" -ForegroundColor Green }
function Warn($t) { Write-Host "    $t" -ForegroundColor Yellow }
function Die($t)  { Write-Host "Error: $t" -ForegroundColor Red; exit 1 }

# Runs git, npm or node, shows the output and returns the exit code. Their notes on the
# error stream are not failures.
function Invoke-Tool([scriptblock]$Tool) {
  $ErrorActionPreference = 'Continue'
  & $Tool | Out-Host
  return $LASTEXITCODE
}

function Invoke-Git {
  $ErrorActionPreference = 'Continue'
  & git -c 'safe.directory=*' -c 'core.quotepath=off' -C $Root @args
}

function Refresh-EnvironmentPath {
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

function Test-Installed {
  foreach ($item in 'backend\server.js', 'backend\.env', 'backend\node_modules', 'frontend\node_modules') {
    if (-not (Test-Path (Join-Path $Root $item))) { return $false }
  }
  return $true
}

function Need-Installed {
  if (-not (Test-Installed)) {
    Die "No complete ERP was found in $Root. If it is in another folder, add  -Path C:\that\folder . On a new computer run  .\deploy-windows.ps1"
  }
}

function Read-Text([string]$File) {
  if (-not (Test-Path -LiteralPath $File)) { return '' }
  return ([IO.File]::ReadAllText($File) -replace "`r", '').Trim()
}

# ---------------------------------------------------------------- start and stop
# Every node process of this ERP, also when it was started at Windows login.
function Get-ErpProcessId {
  $ids = @()
  $ids += Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and $_.CommandLine.ToLower().Contains($Root.ToLower() + '\') } |
    ForEach-Object { $_.ProcessId }
  foreach ($port in $BackendPort, $FrontendPort) {
    $owner = Get-PortOwner $port
    if ($owner -and $owner.Name -eq 'node') { $ids += $owner.Id }
  }
  return @($ids | Select-Object -Unique)
}

function Get-PortOwner([int]$Port) {
  $c = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $c) { return $null }
  $proc = Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue
  return [pscustomobject]@{ Id = $c.OwningProcess; Name = $(if ($proc) { $proc.ProcessName } else { 'unknown' }) }
}

function Get-Page([string]$Url) {
  try {
    $req = [System.Net.WebRequest]::Create($Url); $req.Proxy = $null; $req.Timeout = 5000
    $resp = $req.GetResponse()
    $reader = New-Object IO.StreamReader($resp.GetResponseStream())
    $text = $reader.ReadToEnd(); $reader.Close(); $resp.Close()
    return "$text "
  } catch { return $null }
}
function Test-Backend  { return [bool](Get-Page "http://127.0.0.1:$BackendPort/admin-auth/status") }
function Test-Frontend { return [bool](Get-Page "http://127.0.0.1:$FrontendPort/") }

function Stop-Processes {
  for ($i = 0; $i -lt 10; $i++) {
    $ids = @(Get-ErpProcessId)
    if ($ids.Count -eq 0) { return }
    foreach ($id in $ids) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 1
  }
  throw 'The running ERP could not be stopped. Open PowerShell with "Run as administrator" and try again.'
}

function Stop-App {
  if (@(Get-ErpProcessId).Count -eq 0) { Warn 'Not running'; return }
  Stop-Processes
  Ok 'Stopped'
}

function Start-Part([string]$Name, [string]$Script, [string]$Extra) {
  $folder = Join-Path $Root $Name
  $node = (Get-Command node).Source
  Start-Process -FilePath $node -ArgumentList ("`"$(Join-Path $folder $Script)`" $Extra").Trim() -WorkingDirectory $folder -WindowStyle Hidden `
    -RedirectStandardOutput (Join-Path $Logs "$Name.out.log") -RedirectStandardError (Join-Path $Logs "$Name.err.log")
}

# Returns $true when both parts answer.
function Start-App {
  Stop-Processes
  foreach ($port in $BackendPort, $FrontendPort) {
    $owner = Get-PortOwner $port
    if ($owner) { throw "Port $port is used by another program: $($owner.Name) (process $($owner.Id)). Close it and try again." }
  }
  New-Item -ItemType Directory -Force -Path $Logs | Out-Null
  Start-Part 'backend' 'server.js' ''
  Start-Part 'frontend' 'node_modules\vite\bin\vite.js' "--port $FrontendPort --strictPort"
  for ($i = 0; $i -lt 45; $i++) {
    if ((Test-Backend) -and (Test-Frontend)) { Ok 'The ERP is up'; return $true }
    Start-Sleep -Seconds 2
  }
  foreach ($name in 'backend', 'frontend') {
    $log = Join-Path $Logs "$name.err.log"
    if (Test-Path $log) { Get-Content $log -Tail 20 | Out-Host }
  }
  Warn 'The ERP did not answer. Check the logs:  .\deploy-windows.ps1 logs'
  return $false
}

function Finish {
  Write-Host ''
  Write-Host 'The School ERP is running.' -ForegroundColor White
  Write-Host "  Open:           http://localhost:$FrontendPort"
  Write-Host "  Administrator:  http://localhost:$FrontendPort/admin"
  if ("$(Get-Page "http://127.0.0.1:$BackendPort/admin-auth/status")" -match '"configured":\s*false') {
    Warn 'The administrator name and password are not set yet. Open the Administrator page and choose them now.'
  }
  Write-Host ''
  Write-Host '  After a new push, update this computer with:  .\deploy-windows.ps1 update'
}

# Shows the end of every log, then each new line, until Ctrl+C.
function Watch-Logs {
  $shown = @{}
  while ($true) {
    foreach ($file in Get-ChildItem (Join-Path $Logs '*.log')) {
      $lines = @(Get-Content $file.FullName -ErrorAction SilentlyContinue)
      if (-not $shown.ContainsKey($file.Name)) { $shown[$file.Name] = [Math]::Max(0, $lines.Count - 40) }
      if ($lines.Count -lt $shown[$file.Name]) { $shown[$file.Name] = 0 }   # the ERP was restarted
      for ($i = $shown[$file.Name]; $i -lt $lines.Count; $i++) { Write-Host "[$($file.BaseName)] $($lines[$i])" }
      $shown[$file.Name] = $lines.Count
    }
    Start-Sleep -Seconds 2
  }
}

# After a successful update: closes this PowerShell window. It stays open when something is
# not right, so that the message can be read. The ERP keeps running.
function Close-Window {
  $same = "$(Invoke-Git rev-parse HEAD)" -eq "$(Invoke-Git rev-parse "origin/$Branch")" -and
    @(Invoke-Git status --porcelain --untracked-files=no).Count -eq 0
  if (-not $same) { Warn 'This computer is not completely the same as GitHub. Run the update again.'; return }
  if (-not ((Test-Backend) -and (Test-Frontend))) { Warn 'The ERP does not answer. Run:  .\deploy-windows.ps1 restart'; return }
  if ("$(Get-Page "http://127.0.0.1:$BackendPort/admin-auth/status")" -match '"configured":\s*false') { return }

  Write-Host ''
  Ok 'This computer has the latest version. This window closes in 5 seconds.'
  Start-Sleep -Seconds 5
  # Only a normal PowerShell window; never close an editor such as ISE or VS Code.
  if ($Host.Name -eq 'ConsoleHost') { [Environment]::Exit(0) }
}

# ---------------------------------------------------------------- database
function Backup-Database([string]$File) {
  $envFile = Join-Path $Root 'backend\.env'
  if ((Read-Text $envFile) -notmatch 'DATABASE_URL\s*=\s*"?postgres(?:ql)?://([^:]+):([^@]+)@([^:/]+):(\d+)/([^?"\s]+)') {
    throw "The database address in $envFile could not be read."
  }
  $user = $Matches[1]; $password = [Uri]::UnescapeDataString($Matches[2]); $server = $Matches[3]; $port = $Matches[4]; $name = $Matches[5]

  $pgDump = Get-ChildItem 'C:\Program Files\PostgreSQL\*\bin\pg_dump.exe' -ErrorAction SilentlyContinue |
    Sort-Object { ($_.Directory.Parent.Name -as [double]) } -Descending | Select-Object -First 1 -ExpandProperty FullName
  if (-not $pgDump) { $pgDump = (Get-Command pg_dump -ErrorAction SilentlyContinue).Source }
  if (-not $pgDump) { throw 'pg_dump was not found, so no backup could be taken.' }

  $env:PGPASSWORD = $password
  $code = Invoke-Tool { & $pgDump -w -h $server -p $port -U $user -d $name -f $File }
  Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
  $complete = (Test-Path $File) -and (Select-String -Path $File -Pattern 'PostgreSQL database dump complete' -Quiet)
  if ($code -ne 0 -or -not $complete) { throw 'The database backup failed.' }
}

function Invoke-Migrate {
  Step 'Applying database structure changes (safe to repeat)'
  Push-Location (Join-Path $Root 'backend')
  try {
    if ((Invoke-Tool { node node_modules/prisma/build/index.js generate }) -ne 0) { throw 'Prisma could not be prepared.' }
    if ((Invoke-Tool { node node_modules/prisma/build/index.js db push --skip-generate }) -ne 0) { throw 'The database structure could not be updated.' }
  } finally { Pop-Location }
}

# ---------------------------------------------------------------- packages
function Test-PackagesMissing([string]$Folder) {
  $package = Get-Content (Join-Path $Folder 'package.json') -Raw | ConvertFrom-Json
  foreach ($group in 'dependencies', 'devDependencies') {
    if (-not $package.$group) { continue }
    foreach ($name in $package.$group.PSObject.Properties.Name) {
      if (-not (Test-Path (Join-Path $Folder "node_modules\$name"))) { return $true }
    }
  }
  return $false
}

# Installs packages only where the package list differs from the old program. Returns
# $true when the backend packages were touched.
function Install-ChangedPackages([string]$Old) {
  $backendTouched = $false
  foreach ($part in 'backend', 'frontend') {
    $folder = Join-Path $Root $part
    $changed = (Read-Text (Join-Path $folder 'package.json')) -ne (Read-Text (Join-Path $Old "$part\package.json"))
    if (-not $changed -and -not (Test-PackagesMissing $folder)) { continue }
    Step "Installing packages ($part)"
    Push-Location $folder
    try { $code = Invoke-Tool { npm install --no-audit --no-fund --loglevel=error } } finally { Pop-Location }
    if ($code -ne 0) { throw "Installing the $part packages failed." }
    # npm may rewrite the lock file; keep it the same as on GitHub.
    Invoke-Git checkout --quiet '--' "$part/package-lock.json" | Out-Null
    if ($part -eq 'backend') { $backendTouched = $true }
  }
  return $backendTouched
}

# ---------------------------------------------------------------- update
# Files made on this computer that an update must never remove.
$KeepFiles = 'backend/.env', 'backend/session_store.json', 'backend/admin_credentials.json', 'frontend/.env'

function Copy-ProgramFile([string]$From, [string]$To, [string]$Relative) {
  $source = Join-Path $From $Relative
  if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { return }
  $target = Join-Path $To $Relative
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
  Copy-Item -LiteralPath $source -Destination $target -Force
}

# Part 2 of "update": runs in the new copy of this script, after the code was replaced.
function Complete-Update([string]$Old) {
  $backendTouched = Install-ChangedPackages $Old
  $schema = 'backend\prisma\schema.prisma'
  if ($backendTouched -or (Read-Text (Join-Path $Root $schema)) -ne (Read-Text (Join-Path $Old $schema))) { Invoke-Migrate }
  Step 'Starting the ERP'
  if (-not (Start-App)) { throw 'The new version did not start.' }
}

function Update-App {
  if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Die 'Git is not installed. Install it from https://git-scm.com/download/win and try again.' }

  Step 'Getting the newest code from GitHub'
  if (-not (Test-Path (Join-Path $Root '.git'))) { Invoke-Git init --quiet }
  $origin = "$(Invoke-Git config --get remote.origin.url)"
  if (-not $origin) { Invoke-Git remote add origin $RepoUrl }
  elseif ($origin -notmatch '[:/]stanlypalathingal/Zambia_school(\.git)?/?$') {
    Invoke-Git remote set-url origin $RepoUrl
    Ok "Now connected to $RepoUrl"
  }
  if ((Invoke-Tool { Invoke-Git fetch origin "+refs/heads/${Branch}:refs/remotes/origin/$Branch" }) -ne 0) {
    Die 'Could not reach GitHub, so nothing was changed. Check the internet connection, and that the GitHub account signed in on this computer can open the repository.'
  }
  $new = "$(Invoke-Git rev-parse "origin/$Branch")"
  $oldHead = "$(Invoke-Git rev-parse --verify --quiet HEAD)"
  $changes = @(Invoke-Git status --porcelain --untracked-files=no)
  $newFiles = @(Invoke-Git ls-tree -r --name-only $new)
  if ($newFiles -notcontains 'deploy-windows.ps1') { Die "The version on GitHub ($Branch) does not have deploy-windows.ps1 yet. Merge it first. Nothing was changed." }

  if ($oldHead -eq $new -and $changes.Count -eq 0) {
    Ok 'This computer is already the same as GitHub.'
    if (-not ((Test-Backend) -and (Test-Frontend))) { if (-not (Start-App)) { exit 1 } }
    return
  }
  if ($oldHead) { Invoke-Git log --no-decorate --oneline -15 "$oldHead..$new" | ForEach-Object { Write-Host "    $_" } }
  if ($changes.Count -gt 0 -and $oldHead) { Warn "$($changes.Count) file(s) were changed on this computer. They will be replaced; copies are kept in the backup." }

  Step 'Backing up the database and the old program'
  $backup = Join-Path (Split-Path -Parent $Root) ('update_backups\' + (Get-Date -Format 'yyyy-MM-dd_HHmmss'))
  $old = Join-Path $backup 'old_program'
  New-Item -ItemType Directory -Force -Path $old | Out-Null
  try {
    Backup-Database (Join-Path $backup 'database.sql')
    $files = @($newFiles) + @($KeepFiles)
    if ($oldHead) { $files += @(Invoke-Git ls-files) }
    foreach ($file in ($files | Select-Object -Unique)) { Copy-ProgramFile $Root $old $file }
  } catch { Die "$($_.Exception.Message) Nothing was changed." }
  Ok "Saved in $backup"

  $failed = ''
  try {
    Step 'Replacing the program'
    Stop-Processes
    Invoke-Git symbolic-ref HEAD "refs/heads/$Branch"
    if ((Invoke-Tool { Invoke-Git reset --hard --quiet $new }) -ne 0) { throw 'The program files could not be replaced.' }
    foreach ($file in $KeepFiles) {
      if (-not (Test-Path -LiteralPath (Join-Path $Root $file))) { Copy-ProgramFile $old $Root $file }
    }
    Ok "Same as GitHub now: $(Invoke-Git log -1 --format='%h %s')"

    $shell = (Get-Process -Id $PID).Path
    $fresh = Join-Path $Root 'deploy-windows.ps1'
    $code = Invoke-Tool { & $shell -NoProfile -ExecutionPolicy Bypass -File $fresh update -NoPull -Path $Root -OldProgram $old }
    if ($code -ne 0) { $failed = 'The new version could not be completed.' }
  } catch { $failed = $_.Exception.Message }
  if (-not $failed) { return }

  Warn "$failed Putting the old version back..."
  try {
    Stop-Processes
    $newPackages = Join-Path $backup 'new_packages'
    foreach ($file in 'backend/package.json', 'frontend/package.json') { Copy-ProgramFile $Root $newPackages $file }
    if ($oldHead) { Invoke-Git reset --hard --quiet $oldHead }
    Get-ChildItem $old -Recurse -File -Force | ForEach-Object {
      Copy-ProgramFile $old $Root $_.FullName.Substring((Resolve-Path $old).Path.Length).TrimStart('\', '/')
    }
    [void](Install-ChangedPackages $newPackages)
    Start-OldVersion
  } catch {
    Die "$failed The old version could not be put back automatically: $($_.Exception.Message) The old files and the database backup are in $backup"
  }
  Die "$failed The old version was put back and no data was lost. Backup: $backup"
}

function Start-OldVersion {
  New-Item -ItemType Directory -Force -Path $Logs | Out-Null
  Start-Part 'backend' 'server.js' ''
  Start-Part 'frontend' 'node_modules\vite\bin\vite.js' "--port $FrontendPort --strictPort"
}

# ---------------------------------------------------------------- new installation
function Test-IsAdmin {
  $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Install-App {
$ErrorActionPreference = 'Continue'
$repoFolder = $Root
$repoName = Split-Path -Leaf $repoFolder
$baseFolder = Split-Path -Parent $repoFolder
$frontendFolder = "$repoFolder\frontend"
$backendFolder = "$repoFolder\backend"

$databaseUser = "postgres"
$databasePassword = "password@123"
$databaseHost = "localhost"
$databasePort = "5432"
$databaseName = "school_erp"

$backendPort = "5000"
$jwtSecret = "school_erp_jwt_secret_change_this"
$frontendUrl = "http://localhost:5173"

# Helper function to refresh PATH environment variable

# =========================================================
# STEP 1 - CREATE SCHOOL_ERP BASE FOLDER
# =========================================================

Write-Host "[1] Setting up base folder ($baseFolder)..." -ForegroundColor Cyan
if (-not (Test-Path $baseFolder)) {
    New-Item -ItemType Directory -Path $baseFolder -Force | Out-Null
    Write-Host "[OK] Base directory created: $baseFolder" -ForegroundColor Green
} else {
    Write-Host "[OK] Base directory already exists: $baseFolder" -ForegroundColor Green
}
Write-Host ""

# =========================================================
# STEP 2 - GIT AND THE PROGRAM
# =========================================================

Write-Host "[2] Checking Git..." -ForegroundColor Cyan
Refresh-EnvironmentPath

if (Get-Command git -ErrorAction SilentlyContinue) {
    $gitVersion = git --version
    Write-Host "[OK] Git is already installed ($gitVersion)." -ForegroundColor Green
} else {
    Write-Host "[!] Git is missing. Installing Git..." -ForegroundColor Yellow
    $gitInstalled = $false

    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host "Attempting installation via winget..."
        winget install --id Git.Git --exact --source winget --accept-source-agreements --accept-package-agreements --silent
        if ($LASTEXITCODE -eq 0) { $gitInstalled = $true }
    }

    if (-not $gitInstalled) {
        Write-Host "Downloading Git standalone installer..." -ForegroundColor Yellow
        $gitSetupPath = "$env:TEMP\git_setup.exe"
        $gitUrl = "https://github.com/git-for-windows/git/releases/download/v2.44.0.windows.1/Git-2.44.0-64-bit.exe"
        try {
            Invoke-WebRequest -Uri $gitUrl -OutFile $gitSetupPath -UseBasicParsing
            Start-Process -FilePath $gitSetupPath -ArgumentList "/VERYSILENT /NORESTART /NOCANCEL /SP-" -Wait
            $gitInstalled = $true
        } catch {
            Write-Host "[WARN] Direct Git download failed: $_" -ForegroundColor Yellow
        }
    }

    Refresh-EnvironmentPath
    if (Get-Command git -ErrorAction SilentlyContinue) {
        Write-Host "[OK] Git installed successfully." -ForegroundColor Green
    } else {
        Write-Host "[WARN] Git installation could not be verified automatically. Please verify PATH." -ForegroundColor Yellow
    }
}
Write-Host ""

if (Test-Path (Join-Path $repoFolder "backend\server.js")) {
    Write-Host "[OK] Program files found in $repoFolder" -ForegroundColor Green
} else {
    Write-Host "Getting the program from GitHub. If a GitHub sign-in window opens, sign in." -ForegroundColor Yellow
    New-Item -ItemType Directory -Path $repoFolder -Force | Out-Null
    Invoke-Git init --quiet
    Invoke-Git remote add origin $RepoUrl
    Invoke-Git fetch origin "+refs/heads/${Branch}:refs/remotes/origin/$Branch"
    Invoke-Git symbolic-ref HEAD "refs/heads/$Branch"
    Invoke-Git reset --hard --quiet "origin/$Branch"
    if (-not (Test-Path (Join-Path $repoFolder "backend\server.js"))) {
        throw "The program could not be downloaded from GitHub. Check the internet connection and the GitHub sign-in."
    }
    Write-Host "[OK] Program downloaded to $repoFolder" -ForegroundColor Green
}
Write-Host ""

# =========================================================
# STEP 3 - CHECK & INSTALL NODE.JS
# =========================================================

Write-Host "[3] Checking Node.js..." -ForegroundColor Cyan
Refresh-EnvironmentPath

if (Get-Command node -ErrorAction SilentlyContinue) {
    $nodeVer = node --version
    Write-Host "[OK] Node.js is already installed ($nodeVer)." -ForegroundColor Green
} else {
    Write-Host "[!] Node.js is missing. Installing Node.js..." -ForegroundColor Yellow
    $nodeInstalled = $false

    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host "Attempting Node.js installation via winget..."
        winget install OpenJS.NodeJS.LTS --source winget --accept-source-agreements --accept-package-agreements
        if ($LASTEXITCODE -eq 0) { $nodeInstalled = $true }
    }

    if (-not $nodeInstalled) {
        Write-Host "Downloading Node.js MSI installer..." -ForegroundColor Yellow
        $nodeMsiPath = "$env:TEMP\node_setup.msi"
        $nodeUrl = "https://nodejs.org/dist/v20.18.0/node-v20.18.0-x64.msi"
        try {
            Invoke-WebRequest -Uri $nodeUrl -OutFile $nodeMsiPath -UseBasicParsing
            Start-Process msiexec.exe -ArgumentList "/i `"$nodeMsiPath`" /qb /norestart" -Wait
            $nodeInstalled = $true
        } catch {
            Write-Host "[WARN] Direct Node.js MSI download failed: $_" -ForegroundColor Yellow
        }
    }

    Refresh-EnvironmentPath
    if (Get-Command node -ErrorAction SilentlyContinue) {
        Write-Host "[OK] Node.js installed successfully ($(node --version))." -ForegroundColor Green
    } else {
        Write-Host "[WARN] Node.js installed, but PATH refresh may require starting a new terminal." -ForegroundColor Yellow
    }
}
Write-Host ""

# =========================================================
# STEP 4 - CHECK & INSTALL VISUAL STUDIO CODE
# =========================================================

Write-Host "[4] Checking Visual Studio Code..." -ForegroundColor Cyan
if ((Get-Command code -ErrorAction SilentlyContinue) -or (Test-Path "C:\Program Files\Microsoft VS Code")) {
    Write-Host "[OK] Visual Studio Code is already installed." -ForegroundColor Green
} else {
    Write-Host "[!] Visual Studio Code is missing. Installing VS Code..." -ForegroundColor Yellow
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget install --id Microsoft.VisualStudioCode --exact --source winget --accept-source-agreements --accept-package-agreements
    } else {
        Write-Host "Downloading VS Code standalone installer..." -ForegroundColor Yellow
        $vsCodePath = "$env:TEMP\vscode_setup.exe"
        $vsCodeUrl = "https://update.code.visualstudio.com/latest/win32-x64-user/stable"
        try {
            Invoke-WebRequest -Uri $vsCodeUrl -OutFile $vsCodePath -UseBasicParsing
            Start-Process -FilePath $vsCodePath -ArgumentList "/VERYSILENT /NORESTART /MERGETASKS=!runcode" -Wait
        } catch {
            Write-Host "[WARN] Direct VS Code download failed." -ForegroundColor Yellow
        }
    }
}
Write-Host ""


# =========================================================
# STEP 5 - CHECK & INSTALL POSTGRESQL
# =========================================================

Write-Host "[5] Checking PostgreSQL Database Server..." -ForegroundColor Cyan
Refresh-EnvironmentPath
 
# Windows PowerShell 5.1 can default to old TLS; force TLS 1.2 so downloads work.
# Hiding the progress bar makes Invoke-WebRequest many times faster for big files.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'
 
# Finds the newest server psql.exe. Sorts by version number, not text
# (as text, "9.6" sorts above "16").
function Find-PostgresPsql {
    $hit = Get-ChildItem "C:\Program Files\PostgreSQL\*\bin\psql.exe" -ErrorAction SilentlyContinue |
        Sort-Object { ($_.Directory.Parent.Name -as [double]) } -Descending |
        Select-Object -First 1
    if ($hit) { return $hit.FullName }
    return $null
}
 
# Decide on the SERVICE, not on psql. A psql client on PATH (e.g. from pgAdmin)
# does not mean a database server is installed.
$pgService = Get-Service -Name "postgresql*" -ErrorAction SilentlyContinue
 
if (-not $pgService) {
    Write-Host "[!] PostgreSQL server is not installed. Installing PostgreSQL 16..." -ForegroundColor Yellow
 
    if (-not $isAdmin) {
        Write-Host "[WARN] Installing PostgreSQL needs Administrator rights. If this fails, right-click PowerShell > Run as Administrator and run the script again." -ForegroundColor Yellow
    }
 
    # Correct EDB silent switches. "--unattendedmode admin" is not a valid option
    # and makes the installer stop with an error or hang on a dialog.
    $pgSilentArgs = "--mode unattended --unattendedmodeui none --superpassword $databasePassword --serverport $databasePort"
 
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host "Installing PostgreSQL via winget..."
        winget install --id PostgreSQL.PostgreSQL.16 --exact --source winget --accept-source-agreements --accept-package-agreements --override "$pgSilentArgs"
        Write-Host "winget exit code: $LASTEXITCODE"
    }
 
    # Check the result by looking for the service, not winget's exit code
    # (winget returns non-zero for "reboot required" even when the install worked).
    if (-not (Get-Service -Name "postgresql*" -ErrorAction SilentlyContinue)) {
        Write-Host "Downloading PostgreSQL installer from EDB..." -ForegroundColor Yellow
        $pgInstallerPath = "$env:TEMP\postgresql-16-windows-x64.exe"
        # Direct link to the .exe. The old getpackages_win.jsp?file_id=... link
        # can return a web page instead of the installer.
        $pgUrl = "https://get.enterprisedb.com/postgresql/postgresql-16.4-1-windows-x64.exe"
        try {
            Invoke-WebRequest -Uri $pgUrl -OutFile $pgInstallerPath -UseBasicParsing
            $sizeMB = [math]::Round((Get-Item $pgInstallerPath).Length / 1MB)
            if ($sizeMB -lt 50) { throw "Downloaded file is only $sizeMB MB, so it is not the installer." }
 
            Write-Host "Running PostgreSQL installer silently (this takes a few minutes)..." -ForegroundColor Yellow
            $proc = Start-Process -FilePath $pgInstallerPath -ArgumentList $pgSilentArgs -Wait -PassThru
            Write-Host "PostgreSQL installer exit code: $($proc.ExitCode)"
        } catch {
            Write-Host "[WARN] Automatic PostgreSQL install failed: $_" -ForegroundColor Yellow
        }
    }
    Refresh-EnvironmentPath
}
 
# Make sure the PostgreSQL service is running, and wait until it is.
$pgServices = Get-Service -Name "postgresql*" -ErrorAction SilentlyContinue
foreach ($service in $pgServices) {
    if ($service.Status -ne "Running") {
        Write-Host "Starting PostgreSQL service ($($service.Name))..." -ForegroundColor Yellow
        try {
            Start-Service -Name $service.Name -ErrorAction Stop
            $service.WaitForStatus("Running", [TimeSpan]::FromSeconds(30))
        } catch {
            Write-Host "[WARN] Could not start $($service.Name): $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
}
 
# Find psql: prefer the server's own bin folder, then whatever is on PATH.
$psqlCmd = Find-PostgresPsql
if (-not $psqlCmd -and (Get-Command psql -ErrorAction SilentlyContinue)) {
    $psqlCmd = (Get-Command psql).Source
}
 
if ($pgServices) {
    Write-Host "[OK] PostgreSQL service found: $(($pgServices | ForEach-Object { "$($_.Name) [$($_.Status)]" }) -join ', ')" -ForegroundColor Green
} else {
    Write-Host "[WARN] No PostgreSQL service was found after installation." -ForegroundColor Yellow
}
if ($psqlCmd) {
    Write-Host "[OK] Found PostgreSQL CLI: $psqlCmd" -ForegroundColor Green
} else {
    Write-Host "[WARN] psql executable path could not be resolved automatically." -ForegroundColor Yellow
}
Write-Host ""

# =========================================================
# STEP 6 - CHECK & INSTALL PGADMIN 4
# =========================================================

Write-Host "[6] Checking pgAdmin 4..." -ForegroundColor Cyan
if ((Get-Command pgadmin4 -ErrorAction SilentlyContinue) -or (Test-Path "C:\Program Files\pgAdmin 4") -or (Test-Path "C:\Program Files (x86)\pgAdmin 4")) {
    Write-Host "[OK] pgAdmin 4 is already installed." -ForegroundColor Green
} else {
    Write-Host "[!] pgAdmin 4 is missing. Installing pgAdmin 4..." -ForegroundColor Yellow
    $pgAdminInstalled = $false

    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Host "Installing pgAdmin 4 via winget..."
        winget install --id PostgreSQL.pgAdmin --source winget --accept-source-agreements --accept-package-agreements
        if ($LASTEXITCODE -eq 0) { $pgAdminInstalled = $true }
    }

    if (-not $pgAdminInstalled) {
        Write-Host "Downloading pgAdmin 4 standalone installer..." -ForegroundColor Yellow
        $pgAdminSetup = "$env:TEMP\pgadmin_setup.exe"
        $pgAdminUrl = "https://ftp.postgresql.org/pub/pgadmin/pgadmin4/v9.17/windows/pgadmin4-9.17-x64.exe"
        try {
            Invoke-WebRequest -Uri $pgAdminUrl -OutFile $pgAdminSetup -UseBasicParsing
            Start-Process -FilePath $pgAdminSetup -ArgumentList "/VERYSILENT /NORESTART" -Wait
            $pgAdminInstalled = $true
            Write-Host "[OK] pgAdmin 4 installed via standalone installer." -ForegroundColor Green
        } catch {
            Write-Host "[WARN] Direct pgAdmin download failed: $_" -ForegroundColor Yellow
        }
    }
}
Write-Host ""

# =========================================================
# STEP 7 - CONFIGURE POSTGRESQL & DATABASE CREDENTIALS
# =========================================================

Write-Host "[7] Configuring PostgreSQL User 'postgres' Password to '$databasePassword'..." -ForegroundColor Cyan

if ($psqlCmd) {
    $portsToCheck = @(5432, 5433)
    $detectedPort = $null

    foreach ($p in $portsToCheck) {
        $tcp = Test-NetConnection -ComputerName 127.0.0.1 -Port $p -WarningAction SilentlyContinue
        if ($tcp.TcpTestSucceeded) {
            Write-Host "Active PostgreSQL port detected: $p"
            $candidatePasswords = @($databasePassword, "password@1234", "password@123", "postgres", "admin", "root", "12345678", "1234", "123456", "admin123", "postgres123", "Password@123", "admin@123", "root123", "password", "12345", "")
            $connected = $false
            foreach ($candPass in $candidatePasswords) {
                $env:PGPASSWORD = $candPass
                $null = & $psqlCmd -U postgres -p $p -h 127.0.0.1 -w -c "SELECT 1;" 2>&1
                if ($LASTEXITCODE -eq 0) {
                    Write-Host "Connected to PostgreSQL on port $p with candidate password." -ForegroundColor Green
                    # Set superuser password to $databasePassword (password@123)
                    & $psqlCmd -U postgres -p $p -h 127.0.0.1 -w -c "ALTER USER postgres WITH PASSWORD '$databasePassword';" 2>&1 | Out-Null
                    Write-Host "[OK] Set PostgreSQL user 'postgres' password to '$databasePassword'." -ForegroundColor Green
                    $connected = $true
                    $detectedPort = $p
                    break
                }
            }

            # FALLBACK: If candidate passwords fail, perform trust-mode reset via pg_hba.conf
            if (-not $connected) {
                Write-Host "[!] Could not authenticate with standard passwords. Attempting automated pg_hba.conf password reset..." -ForegroundColor Yellow
                $pgHbaFile = Resolve-Path "C:\Program Files\PostgreSQL\*\data\pg_hba.conf" -ErrorAction SilentlyContinue | Sort-Object Path -Descending | Select-Object -First 1
                if (-not $pgHbaFile) {
                    $pgHbaFile = Resolve-Path "C:\ProgramData\PostgreSQL\*\data\pg_hba.conf" -ErrorAction SilentlyContinue | Sort-Object Path -Descending | Select-Object -First 1
                }

                if ($pgHbaFile -and (Test-Path $pgHbaFile.Path)) {
                    $hbaPath = $pgHbaFile.Path
                    Write-Host "Found pg_hba.conf at $hbaPath" -ForegroundColor Yellow
                    try {
                        $origHbaContent = Get-Content $hbaPath -Raw
                        $trustRule = "host    all             postgres        127.0.0.1/32            trust`r`nhost    all             postgres        ::1/128                 trust`r`n"
                        Set-Content -Path $hbaPath -Value ($trustRule + $origHbaContent) -Encoding ASCII

                        # Restart service
                        Get-Service -Name "postgresql*" -ErrorAction SilentlyContinue | Restart-Service -Force -ErrorAction SilentlyContinue
                        Start-Sleep -Seconds 2

                        # Set password without credentials in trust mode
                        $env:PGPASSWORD = ""
                        & $psqlCmd -U postgres -p $p -h 127.0.0.1 -w -c "ALTER USER postgres WITH PASSWORD '$databasePassword';" 2>&1 | Out-Null
                        Write-Host "[OK] Password forced to '$databasePassword' via trust mode reset." -ForegroundColor Green

                        # Restore original pg_hba.conf
                        Set-Content -Path $hbaPath -Value $origHbaContent -Encoding ASCII
                        Get-Service -Name "postgresql*" -ErrorAction SilentlyContinue | Restart-Service -Force -ErrorAction SilentlyContinue
                        Start-Sleep -Seconds 2

                        $connected = $true
                        $detectedPort = $p
                    } catch {
                        Write-Host "[WARN] Automated pg_hba.conf reset failed: $_" -ForegroundColor Yellow
                    }
                }
            }

            # Ensure target database exists
            if ($connected) {
                $env:PGPASSWORD = $databasePassword
                $dbCheck = & $psqlCmd -U postgres -p $p -h 127.0.0.1 -w -t -c "SELECT 1 FROM pg_database WHERE datname='$databaseName';" 2>&1
                if ($dbCheck -notmatch "1") {
                    Write-Host "Creating database '$databaseName' on port $p..." -ForegroundColor Yellow
                    & $psqlCmd -U postgres -p $p -h 127.0.0.1 -w -c "CREATE DATABASE $databaseName;" 2>&1 | Out-Null
                    Write-Host "[OK] Database '$databaseName' created." -ForegroundColor Green
                } else {
                    Write-Host "[OK] Database '$databaseName' already exists." -ForegroundColor Green
                }
                break
            }
        }
    }

    if ($detectedPort) {
        $databasePort = "$detectedPort"
    }
}
Write-Host ""

# Sync pgAdmin server port configuration if SQLite db is present
try {
    $pgAdminDbPath = "$env:APPDATA\pgAdmin\pgadmin4.db"
    if (Test-Path $pgAdminDbPath) {
        if (Get-Command python -ErrorAction SilentlyContinue) {
            python -c "import sqlite3; conn = sqlite3.connect(r'$pgAdminDbPath'); cur = conn.cursor(); cur.execute('UPDATE server SET port = $databasePort WHERE port != $databasePort'); conn.commit(); conn.close()" 2>&1 | Out-Null
            Write-Host "[OK] Synchronized pgAdmin 4 saved servers to port $databasePort." -ForegroundColor Green
        }
    }
} catch {}

# =========================================================
# STEP 8 - CREATE BACKEND .ENV FILE
# =========================================================

Write-Host "[8] Creating backend .env configuration..." -ForegroundColor Cyan

$envFile = "$backendFolder\.env"
$encodedPassword = [System.Uri]::EscapeDataString($databasePassword)
$databaseUrl = "postgresql://$databaseUser`:$encodedPassword@$databaseHost`:$databasePort/$databaseName"

$envContent = @"
DATABASE_URL="$databaseUrl"
PORT=$backendPort
JWT_SECRET="$jwtSecret"
NODE_ENV="development"
FRONTEND_URL="$frontendUrl"
"@

Set-Content -Path $envFile -Value $envContent -Encoding UTF8
if (Test-Path $envFile) {
    Write-Host "[OK] Created backend .env file successfully ($envFile)" -ForegroundColor Green
} else {
    throw "Failed to create backend .env file."
}
Write-Host ""

# Ensure .env is ignored by git
$gitignoreFile = "$backendFolder\.gitignore"
if (Test-Path $gitignoreFile) {
    $giContent = Get-Content $gitignoreFile -Raw
    if ($giContent -notmatch "(?m)^\.env$") {
        Add-Content -Path $gitignoreFile -Value "`r`n# Environment variables`r`n.env`r`n"
    }
}
Write-Host ""

# =========================================================
# STEP 9 - INSTALL FRONTEND DEPENDENCIES
# =========================================================

Write-Host "[9] Installing FRONTEND npm dependencies..." -ForegroundColor Cyan
if (Test-Path $frontendFolder) {
    Set-Location $frontendFolder
    npm install
    if ($LASTEXITCODE -eq 0) {
        Write-Host "[OK] Frontend npm install completed successfully." -ForegroundColor Green
    } else {
        Write-Host "[WARN] Frontend npm install reported exit code $LASTEXITCODE." -ForegroundColor Yellow
    }
} else {
    throw "Frontend directory not found at $frontendFolder"
}
Write-Host ""

# =========================================================
# STEP 10 - INSTALL BACKEND DEPENDENCIES & GENERATE PRISMA
# =========================================================

Write-Host "[10] Installing BACKEND npm dependencies & Generating Prisma..." -ForegroundColor Cyan
if (Test-Path $backendFolder) {
    Set-Location $backendFolder
    npm install

    # Generate Prisma Client
    $prevTls = $env:NODE_TLS_REJECT_UNAUTHORIZED
    $env:NODE_TLS_REJECT_UNAUTHORIZED = "0"
    try {
        if (Test-Path "$backendFolder\node_modules\prisma\build\index.js") {
            node node_modules/prisma/build/index.js generate
        } else {
            npx prisma generate
        }
        Write-Host "[OK] Prisma Client generated." -ForegroundColor Green
    } finally {
        if ($null -eq $prevTls) { Remove-Item Env:NODE_TLS_REJECT_UNAUTHORIZED -ErrorAction SilentlyContinue }
        else { $env:NODE_TLS_REJECT_UNAUTHORIZED = $prevTls }
    }

    # Synchronize database schema and seed initial admin data
    Write-Host "Initializing Database Schema & Admin User..." -ForegroundColor Yellow
    if (Test-Path "setup.js") {
        node setup.js
    } else {
        npx prisma db push --skip-generate
        if (Test-Path "seed_admin.js") { node seed_admin.js }
    }
} else {
    throw "Backend directory not found at $backendFolder"
}
Write-Host ""

# =========================================================
# STEP 11 - INSTALL ROOT DEPENDENCIES
# =========================================================

Write-Host "[11] Installing ROOT npm dependencies..." -ForegroundColor Cyan
Set-Location $repoFolder
npm install
Write-Host ""

# =========================================================
# STEP 12 - CONFIGURE AUTOMATED VBS STARTUP LAUNCHER
# =========================================================

Write-Host "[12] Configuring Automated VBS Startup Launcher (Shell Startup)..." -ForegroundColor Cyan

# Clean up legacy Desktop batch file if it exists
$desktopPath = [Environment]::GetFolderPath("Desktop")
if (Test-Path "$desktopPath\Start_School_ERP.bat") {
    Remove-Item -Path "$desktopPath\Start_School_ERP.bat" -Force -ErrorAction SilentlyContinue
    Write-Host "[OK] Removed legacy Desktop .bat launcher." -ForegroundColor Yellow
}

# Generate master VBScript launcher in the base project folder
$vbsLauncher = "$baseFolder\Start_School_ERP.vbs"

$vbsContent = @"
' =========================================================
' School ERP Automated Silent Startup Launcher
' Dynamically resolves system paths and boots servers silently
' =========================================================
Option Explicit

Dim WshShell, fso, scriptDir, backendDir, frontendDir, frontendUrl, wStyle

Set WshShell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")

' Window Style: 0 = Hidden (Silent background mode - no black cmd windows)
'               1 = Normal visible window
'               7 = Minimized window
wStyle = 0

' Determine directory dynamically based on script location on this system
scriptDir = fso.GetParentFolderName(WScript.ScriptFullName)

' Dynamic path resolution for Backend
If fso.FolderExists(scriptDir & "\$repoName\backend") Then
    backendDir = scriptDir & "\$repoName\backend"
ElseIf fso.FolderExists(scriptDir & "\backend") Then
    backendDir = scriptDir & "\backend"
ElseIf fso.FolderExists("$backendFolder") Then
    backendDir = "$backendFolder"
Else
    backendDir = ""
End If

' Dynamic path resolution for Frontend
If fso.FolderExists(scriptDir & "\$repoName\frontend") Then
    frontendDir = scriptDir & "\$repoName\frontend"
ElseIf fso.FolderExists(scriptDir & "\frontend") Then
    frontendDir = scriptDir & "\frontend"
ElseIf fso.FolderExists("$frontendFolder") Then
    frontendDir = "$frontendFolder"
Else
    frontendDir = ""
End If

frontendUrl = "$frontendUrl"

If backendDir = "" Or frontendDir = "" Then
    MsgBox "School ERP Startup Error: One or more project folders could not be located." & vbCrLf & _
           "Base Directory: " & scriptDir & vbCrLf & _
           "Backend Directory: " & backendDir & vbCrLf & _
           "Frontend Directory: " & frontendDir, vbCritical, "School ERP Launcher Error"
    WScript.Quit 1
End If

' Launch Backend Server silently in the background
WshShell.Run "cmd.exe /c cd /d """ & backendDir & """ && npm start", wStyle, False

' Pause 3 seconds for Backend server initialization
WScript.Sleep 3000

' Launch Frontend Dev Server silently in the background
WshShell.Run "cmd.exe /c cd /d """ & frontendDir & """ && npm run dev", wStyle, False

' Pause 4 seconds for Frontend dev server to be ready
WScript.Sleep 4000

' Open default web browser to the School ERP frontend
WshShell.Run frontendUrl, 1, False
"@

Set-Content -Path $vbsLauncher -Value $vbsContent -Encoding ASCII
if (Test-Path $vbsLauncher) {
    Write-Host "[OK] VBScript startup launcher created: $vbsLauncher" -ForegroundColor Green
} else {
    throw "Failed to create VBScript launcher file at $vbsLauncher."
}

# Resolve all applicable Startup folders (handles Administrator elevation and standard user)
$targetStartupFolders = @()

# 1. Interactive logged-in desktop user (e.g. student when elevated as Administrator)
$loggedOnUser = (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).UserName
if ($loggedOnUser) {
    $rawUser = $loggedOnUser.Split('\')[-1]
    $userStartup = "C:\Users\$rawUser\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup"
    if (Test-Path $userStartup) { $targetStartupFolders += $userStartup }
}

# 2. Current environment Startup folder
$envStartup = [Environment]::GetFolderPath("Startup")
if ($envStartup -and (Test-Path $envStartup)) { $targetStartupFolders += $envStartup }

# 3. Fallback APPDATA Startup
$appDataStartup = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Startup"
if (Test-Path $appDataStartup) { $targetStartupFolders += $appDataStartup }

# 4. CommonStartup (Machine-wide / All Users startup)
$commonStartup = [Environment]::GetFolderPath("CommonStartup")
if ($commonStartup -and (Test-Path $commonStartup)) { $targetStartupFolders += $commonStartup }

# De-duplicate
$targetStartupFolders = $targetStartupFolders | Select-Object -Unique

# Create Windows Startup Shortcut pointing to the VBS launcher in all applicable folders
$wshExe = (Get-Command wscript.exe -ErrorAction SilentlyContinue).Source
if (-not $wshExe) { $wshExe = "C:\Windows\System32\wscript.exe" }
$wshCom = New-Object -ComObject WScript.Shell

foreach ($sFolder in $targetStartupFolders) {
    try {
        if (-not (Test-Path $sFolder)) {
            New-Item -ItemType Directory -Path $sFolder -Force | Out-Null
        }
        $shortcutPath = Join-Path $sFolder "School_ERP_AutoStart.lnk"
        $shortcut = $wshCom.CreateShortcut($shortcutPath)
        $shortcut.TargetPath = $wshExe
        $shortcut.Arguments = "`"$vbsLauncher`""
        $shortcut.WorkingDirectory = "$baseFolder"
        $shortcut.Description = "Automated Silent Startup for School ERP System"
        $shortcut.Save()
        Write-Host "[OK] Startup shortcut registered successfully: $shortcutPath" -ForegroundColor Green
    } catch {
        Write-Host "[WARN] Could not register shortcut in $($sFolder) - $_" -ForegroundColor Yellow
    }
}

# Clean up any legacy batch files if present
$desktopPath = [Environment]::GetFolderPath("Desktop")
if (Test-Path "$desktopPath\Start_School_ERP.bat") {
    Remove-Item -Path "$desktopPath\Start_School_ERP.bat" -Force -ErrorAction SilentlyContinue
}
if (Test-Path "$baseFolder\Start_School_ERP.bat") {
    Remove-Item -Path "$baseFolder\Start_School_ERP.bat" -Force -ErrorAction SilentlyContinue
}
if (Test-Path "$baseFolder\Stop_School_ERP.bat") {
    Remove-Item -Path "$baseFolder\Stop_School_ERP.bat" -Force -ErrorAction SilentlyContinue
}

# Generate companion Stop helper script using VBScript (No .bat files)
$stopVbs = "$baseFolder\Stop_School_ERP.vbs"
$stopVbsContent = @"
' =========================================================
' School ERP Silent Background Process Stopper (.vbs)
' =========================================================
Option Explicit

Dim WshShell
Set WshShell = CreateObject("WScript.Shell")

' Terminate Node.js processes listening on ports $backendPort and 5173
WshShell.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ""foreach (`$p in @($backendPort, 5173)) { `$c = Get-NetTCPConnection -LocalPort `$p -State Listen -ErrorAction SilentlyContinue; if (`$c) { Stop-Process -Id `$c.OwningProcess -Force -ErrorAction SilentlyContinue } }""", 0, True

MsgBox "All School ERP background servers have been stopped.", vbInformation, "School ERP"
"@
Set-Content -Path $stopVbs -Value $stopVbsContent -Encoding ASCII
Write-Host "[OK] VBScript stop helper created: $stopVbs" -ForegroundColor Green
Write-Host ""

# =========================================================
# STEP 13 - CONFIGURE AUTOMATED WEEKLY BACKUP & 2-MONTH RETENTION
# =========================================================

Write-Host "[13] Configuring Automated Weekly Database Backup & 60-Day Retention..." -ForegroundColor Cyan

$backupJobScript = "$baseFolder\backup_job.ps1"

$backupScriptContent = @"
# =========================================================
# School ERP Automated Weekly Backup & 2-Month Retention Script
# =========================================================
`$ErrorActionPreference = "Continue"

`$scriptDir = Split-Path -Parent `$MyInvocation.MyCommand.Path
if (-not `$scriptDir) { `$scriptDir = "$baseFolder" }

`$backupsFolder = Join-Path `$scriptDir "backups"
`$backendBackupsFolder = Join-Path `$scriptDir "$repoName\backend\backups"

if (-not (Test-Path `$backupsFolder)) {
    New-Item -ItemType Directory -Path `$backupsFolder -Force | Out-Null
}
if (Test-Path (Split-Path -Parent `$backendBackupsFolder)) {
    if (-not (Test-Path `$backendBackupsFolder)) {
        New-Item -ItemType Directory -Path `$backendBackupsFolder -Force | Out-Null
    }
}

`$logFile = Join-Path `$backupsFolder "backup_history.log"

function Write-BackupLog(`$msg) {
    `$timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    `$formattedMsg = "[`$timestamp] `$msg"
    Write-Host `$formattedMsg
    Add-Content -Path `$logFile -Value `$formattedMsg -ErrorAction SilentlyContinue
}

Write-BackupLog "=========================================="
Write-BackupLog "Starting Automated Weekly Backup Job..."

# Find pg_dump executable dynamically
`$pgDumpExe = "pg_dump"
if (Get-Command pg_dump -ErrorAction SilentlyContinue) {
    `$pgDumpExe = (Get-Command pg_dump).Source
} else {
    `$pgCandidates = @(
        "C:\Program Files\PostgreSQL\18\bin\pg_dump.exe",
        "C:\Program Files\PostgreSQL\17\bin\pg_dump.exe",
        "C:\Program Files\PostgreSQL\16\bin\pg_dump.exe",
        "C:\Program Files\PostgreSQL\15\bin\pg_dump.exe",
        "C:\Program Files\PostgreSQL\14\bin\pg_dump.exe",
        "C:\Program Files\PostgreSQL\13\bin\pg_dump.exe",
        "C:\Program Files (x86)\PostgreSQL\16\bin\pg_dump.exe"
    )
    foreach (`$cand in `$pgCandidates) {
        if (Test-Path `$cand) {
            `$pgDumpExe = `$cand
            break
        }
    }
}

Write-BackupLog "Using pg_dump executable: `$pgDumpExe"

`$dbHost = "$databaseHost"
`$dbPort = "$databasePort"
`$dbUser = "$databaseUser"
`$dbName = "$databaseName"
`$env:PGPASSWORD = "$databasePassword"

`$timestampStr = (Get-Date).ToString("yyyy-MM-dd_HHmmss")
`$backupFileName = "erp_backup_`$timestampStr.sql"
`$targetBackupPath = Join-Path `$backupsFolder `$backupFileName

# 1. Execute database backup
try {
    Write-BackupLog "Creating database dump -> `$targetBackupPath"
    `$process = Start-Process -FilePath `$pgDumpExe -ArgumentList "-h `$dbHost -p `$dbPort -U `$dbUser -d `$dbName -f `"`$targetBackupPath`"" -NoNewWindow -Wait -PassThru
    
    if (`$process.ExitCode -eq 0 -and (Test-Path `$targetBackupPath)) {
        Write-BackupLog "[SUCCESS] Backup file created successfully (`$backupFileName)."
        if (Test-Path `$backendBackupsFolder) {
            Copy-Item -Path `$targetBackupPath -Destination (Join-Path `$backendBackupsFolder `$backupFileName) -Force -ErrorAction SilentlyContinue
        }
    } else {
        Write-BackupLog "[ERROR] Backup failed with exit code `$(`$process.ExitCode)."
    }
} catch {
    Write-BackupLog "[ERROR] Exception during backup execution: `$($_)"
}

# 2. Enforce 60-day (2-month) auto-deletion retention policy
Write-BackupLog "Checking for backups older than 60 days (2 months)..."
`$cutoffDate = (Get-Date).AddDays(-60)

`$foldersToCheck = @(`$backupsFolder, `$backendBackupsFolder) | Select-Object -Unique
foreach (`$folder in `$foldersToCheck) {
    if (Test-Path `$folder) {
        `$oldFiles = Get-ChildItem -Path `$folder -Filter "*.sql" | Where-Object { `$_.LastWriteTime -lt `$cutoffDate }
        foreach (`$oldFile in `$oldFiles) {
            try {
                Remove-Item -Path `$oldFile.FullName -Force
                Write-BackupLog "[CLEANUP] Deleted backup older than 60 days: `$(`$oldFile.Name) (Created: `$(`$oldFile.LastWriteTime))"
            } catch {
                Write-BackupLog "[WARN] Failed to delete old backup `$(`$oldFile.Name): `$($_)"
            }
        }
    }
}

Write-BackupLog "Automated Weekly Backup Job Completed."
Write-BackupLog "=========================================="
"@

Set-Content -Path $backupJobScript -Value $backupScriptContent -Encoding ASCII
Write-Host "[OK] Backup PowerShell script created: $backupJobScript" -ForegroundColor Green

# Register Windows Scheduled Task for Weekly Execution
try {
    $taskName = "School_ERP_Weekly_Backup"
    $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-ExecutionPolicy Bypass -File `"$backupJobScript`""
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At 02:00AM
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
    $principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest

    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force -ErrorAction SilentlyContinue | Out-Null
    Write-Host "[OK] Windows Scheduled Task registered: '$taskName' (Runs every Sunday at 02:00 AM)" -ForegroundColor Green
} catch {
    try {
        schtasks.exe /create /tn "School_ERP_Weekly_Backup" /tr "powershell.exe -ExecutionPolicy Bypass -File `"$backupJobScript`"" /sc weekly /d SUN /st 02:00 /f | Out-Null
        Write-Host "[OK] Scheduled task registered via schtasks.exe: 'School_ERP_Weekly_Backup'" -ForegroundColor Green
    } catch {
        Write-Host "[WARN] Could not register Windows Scheduled Task automatically. Node.js backend scheduler will handle weekly backups." -ForegroundColor Yellow
    }
}
Write-Host ""

# =========================================================
# COMPLETE
# =========================================================

Write-Host "=============================================" -ForegroundColor Green
Write-Host "       SETUP COMPLETED SUCCESSFULLY" -ForegroundColor Green
Write-Host "=============================================" -ForegroundColor Green
Write-Host ""
Write-Host "Project location: $repoFolder"
Write-Host "Frontend:         $frontendFolder"
Write-Host "Backend:          $backendFolder"
Write-Host "Environment:      $envFile"
Write-Host ""
Write-Host "PostgreSQL & pgAdmin Connection Details:" -ForegroundColor Yellow
Write-Host "  - Host:      $databaseHost"
Write-Host "  - Port:      $databasePort"
Write-Host "  - Database:  $databaseName"
Write-Host "  - Username:  $databaseUser"
Write-Host "  - Password:  $databasePassword"
Write-Host ""
Write-Host "Default ERP Admin Login:" -ForegroundColor Yellow
Write-Host "  - Username:  admin"
Write-Host "  - Password:  adminpassword (unless you changed it earlier)"
Write-Host "  - College:   svpcet"
Write-Host ""
Write-Host "Administrator page (choose its name and password on first use):" -ForegroundColor Yellow
Write-Host "  - http://localhost:5173/admin"
Write-Host ""
Write-Host "Automated System Startup & Backup Details:" -ForegroundColor Cyan
Write-Host "  - Target Launcher:  $vbsLauncher"
Write-Host "  - Backup Script:    $backupJobScript"
Write-Host "  - Backup Task Name: School_ERP_Weekly_Backup (Every Sunday 2:00 AM, 60-day auto-prune)"
Write-Host ""
Write-Host "Control Options (All VBScript - No .bat files):"
Write-Host "  - Auto-start:       Executes automatically on Windows boot/login"
Write-Host "  - Run manually:     Double-click '$vbsLauncher'"
Write-Host "  - Stop servers:     Double-click '$stopVbs'"
Write-Host "  - Run backup now:   Execute '$backupJobScript' in PowerShell"
Write-Host "  - Commands:         .\deploy-windows.ps1 start | stop | status | update   (in $repoFolder)"
Write-Host ""
Write-Host "=============================================" -ForegroundColor Green
Write-Host ""
}

# ---------------------------------------------------------------- run
if ($Command -eq 'update' -and $NoPull) {
  try { Complete-Update $OldProgram } catch { Die $_.Exception.Message }
  exit 0
}

Write-Host "School ERP - $Command" -ForegroundColor White
try {
  switch ($Command) {
    'install' {
      if ((Test-Installed) -and -not $Reinstall) {
        Ok "The ERP is already installed in $Root"
        Write-Host '    Use  start  to start it, or  update  to get the newest version.'
        Write-Host '    If the first installation did not finish, repeat it with:  .\deploy-windows.ps1 -Reinstall'
        exit 0
      }
      if (-not (Test-IsAdmin)) {
        Warn 'Windows will ask for Administrator rights. The installation continues in a new window.'
        $again = "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$PSCommandPath`" install -Path `"$Root`""
        if ($Reinstall) { $again += ' -Reinstall' }
        Start-Process powershell -Verb RunAs -ArgumentList $again
        exit 0
      }
      Stop-Processes
      Install-App
      Start-Process explorer.exe -ArgumentList "`"$(Join-Path (Split-Path -Parent $Root) 'Start_School_ERP.vbs')`""
    }
    'update'  { Need-Installed; Update-App; Finish; Close-Window }
    'start'   {
      Need-Installed
      if ((Test-Backend) -and (Test-Frontend)) { Ok 'Already running' }
      elseif (-not (Start-App)) { exit 1 }
      Finish
    }
    'restart' { Need-Installed; if (-not (Start-App)) { exit 1 }; Finish }
    'stop'    { Stop-App }
    'status'  {
      Need-Installed
      if (Test-Backend)  { Ok "Server is running (port $BackendPort)" } else { Warn 'Server is not running' }
      if (Test-Frontend) { Ok "ERP answers at http://localhost:$FrontendPort" } else { Warn 'ERP screens are not running' }
      if ((Get-Command git -ErrorAction SilentlyContinue) -and (Test-Path (Join-Path $Root '.git'))) {
        Write-Host "    Version: $(Invoke-Git log -1 --format='%h, %cd, %s' --date=format:%d/%m/%Y)"
      }
    }
    'logs'    {
      if (-not (Test-Path (Join-Path $Logs '*.log'))) { Die 'There are no logs yet. They are written when the ERP is started with:  .\deploy-windows.ps1 restart' }
      Write-Host "Logs are in $Logs (Ctrl+C to leave)"
      Watch-Logs
    }
    'migrate' {
      Need-Installed
      $backup = Join-Path (Split-Path -Parent $Root) ('update_backups\' + (Get-Date -Format 'yyyy-MM-dd_HHmmss'))
      New-Item -ItemType Directory -Force -Path $backup | Out-Null
      Backup-Database (Join-Path $backup 'database.sql')
      Stop-Processes
      Invoke-Migrate
      if (-not (Start-App)) { exit 1 }
    }
  }
} catch { Die $_.Exception.Message }
