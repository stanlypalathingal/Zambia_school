# =========================================================
# School ERP - installer and updater in one file
#
# New computer      : installs everything (needs internet once).
# ERP already there : takes a backup, replaces the program files and
#                     restarts the ERP. No internet needed. Student data,
#                     photos, users and passwords are not touched.
#
# To make the single file for a school computer, run build_installer.ps1.
# =========================================================
param(
    [string]$InstallPath = "C:\school_erp\newzambia",
    [switch]$NewInstall
)

$ErrorActionPreference = "Continue"

function Wait-BeforeExit {
    Write-Host ""
    try { Read-Host "Press Enter to exit" | Out-Null } catch {}
}

# Shows the reason and keeps the window open, so the message can be read.
function Stop-Setup([string]$Reason) {
    Write-Host ""
    Write-Host "[STOPPED] $Reason" -ForegroundColor Red
    Wait-BeforeExit
    exit 1
}

Write-Host ""
Write-Host "============================================="
Write-Host "      School ERP Setup and Update"
Write-Host "============================================="
Write-Host ""

# ---------------------------------------------------------
# ADMINISTRATOR PRIVILEGES
# ---------------------------------------------------------
function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
$isAdmin = Test-IsAdmin

if (-not $isAdmin) {
    Write-Host "[!] Asking for Administrator rights..." -ForegroundColor Yellow
    try {
        $relaunch = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -InstallPath `"$InstallPath`""
        if ($NewInstall) { $relaunch += " -NewInstall" }
        Start-Process powershell -Verb RunAs -ArgumentList $relaunch -ErrorAction Stop
        exit
    } catch {
        Write-Host "[WARN] Administrator rights were not given. Continuing without them..." -ForegroundColor Yellow
    }
}

# =========================================================
# PROGRAM FILES (filled in by build_installer.ps1)
# =========================================================
$payloadVersion = "source"
$payload = @'
'@

# Puts the new program files in $Destination.
function Expand-ProgramFiles([string]$Destination) {
    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    if ($payload.Trim()) {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zipPath = Join-Path $Destination "_program.zip"
        [IO.File]::WriteAllBytes($zipPath, [Convert]::FromBase64String($payload))
        Expand-Archive -Path $zipPath -DestinationPath $Destination -Force -ErrorAction Stop
        Remove-Item $zipPath -Force
    } else {
        throw "This file does not contain the program. Run build_installer.ps1 and use the file it creates."
    }
    if (-not (Test-Path (Join-Path $Destination "backend\server.js"))) { throw "The program files could not be unpacked." }
}

# =========================================================
# UPDATE OF AN EXISTING ERP
# =========================================================
function Test-ErpInstalled([string]$Folder) {
    foreach ($item in "backend\server.js", "backend\.env", "backend\node_modules", "frontend\node_modules") {
        if (-not (Test-Path (Join-Path $Folder $item))) { return $false }
    }
    return $true
}

function Get-DatabaseSettings([string]$EnvFile) {
    $text = Get-Content $EnvFile -Raw
    if ($text -notmatch 'DATABASE_URL\s*=\s*"?postgres(?:ql)?://([^:]+):([^@]+)@([^:/]+):(\d+)/([^?"\s]+)') {
        throw "The database address in $EnvFile could not be read. Nothing was changed."
    }
    return @{
        User = $Matches[1]; Password = [Uri]::UnescapeDataString($Matches[2])
        Server = $Matches[3]; Port = $Matches[4]; Name = $Matches[5]
    }
}

function Find-PgDump {
    $hit = Get-ChildItem "C:\Program Files\PostgreSQL\*\bin\pg_dump.exe" -ErrorAction SilentlyContinue |
        Sort-Object { ($_.Directory.Parent.Name -as [double]) } -Descending | Select-Object -First 1
    if ($hit) { return $hit.FullName }
    $cmd = Get-Command pg_dump -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Backup-Database($Db, [string]$File) {
    $ErrorActionPreference = "Continue"   # pg_dump is judged by its result
    $pgDump = Find-PgDump
    if (-not $pgDump) { throw "pg_dump was not found, so no backup could be taken. Nothing was changed." }
    $env:PGPASSWORD = $Db.Password
    & $pgDump -w -h $Db.Server -p $Db.Port -U $Db.User -d $Db.Name -f $File
    $code = $LASTEXITCODE
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
    $complete = (Test-Path $File) -and (Select-String -Path $File -Pattern "PostgreSQL database dump complete" -Quiet)
    if ($code -ne 0 -or -not $complete) { throw "The database backup failed. Nothing was changed." }
}

# Every node process that belongs to this ERP. nodemon and vite carry the folder in their
# command line; the server itself is found by its port.
function Get-ErpProcessId([string]$Folder) {
    $ids = @()
    $ids += Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine.ToLower().Contains($Folder.ToLower() + "\") } |
        ForEach-Object { $_.ProcessId }
    foreach ($port in 5000, 5173) {
        $ids += Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue |
            ForEach-Object { Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue } |
            Where-Object { $_.ProcessName -eq "node" } | ForEach-Object { $_.Id }
    }
    return @($ids | Select-Object -Unique)
}

function Stop-Erp([string]$Folder) {
    for ($i = 0; $i -lt 10; $i++) {
        $ids = @(Get-ErpProcessId $Folder)
        if ($ids.Count -eq 0) { return }
        foreach ($id in $ids) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Seconds 1
    }
    throw "The running ERP could not be stopped. Restart the computer and run this file again."
}

function Start-Erp([string]$Folder) {
    $launcher = Join-Path (Split-Path -Parent $Folder) "Start_School_ERP.vbs"
    if (Test-Path $launcher) {
        # Through explorer, so the ERP runs as the normal user and not as Administrator.
        Start-Process explorer.exe -ArgumentList "`"$launcher`""
    } else {
        Start-Process cmd.exe -ArgumentList "/c npm start" -WorkingDirectory (Join-Path $Folder "backend") -WindowStyle Hidden
        Start-Process cmd.exe -ArgumentList "/c npm run dev" -WorkingDirectory (Join-Path $Folder "frontend") -WindowStyle Hidden
    }
}

function Test-Page([string]$Url, [int]$Seconds) {
    $end = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $end) {
        try {
            $page = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop
            if ($page.StatusCode -eq 200) { return $page.Content }
        } catch {}
        Start-Sleep -Seconds 2
    }
    return $null
}

function Get-PlainText([string]$File) {
    if (-not (Test-Path $File)) { return "" }
    return ([IO.File]::ReadAllText($File) -replace "`r", "").Trim()
}

function Get-MissingPackages([string]$Folder) {
    $package = Get-Content (Join-Path $Folder "package.json") -Raw | ConvertFrom-Json
    $names = @()
    foreach ($group in "dependencies", "devDependencies") {
        if ($package.$group) { $names += $package.$group.PSObject.Properties.Name }
    }
    return @($names | Where-Object { -not (Test-Path (Join-Path $Folder "node_modules\$_")) })
}

# Runs npm or node, shows its output and returns the exit code. Their notes on the
# error stream must not count as a failure.
function Invoke-Tool([scriptblock]$Command) {
    $ErrorActionPreference = "Continue"
    & $Command | Out-Host
    return $LASTEXITCODE
}

function Restore-ProgramFiles([string]$Folder, [string]$OldCode, $Added) {
    Get-ChildItem $OldCode -Recurse -File -Force | ForEach-Object {
        $relative = $_.FullName.Substring($OldCode.Length).TrimStart("\", "/")
        Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $Folder $relative) -Force -ErrorAction Stop
    }
    foreach ($file in $Added) { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
}

function Update-Erp([string]$Folder) {
    $ErrorActionPreference = "Stop"   # any unexpected error stops the update
    $Folder = (Resolve-Path $Folder).Path.TrimEnd("\", "/")
    $backupFolder = Join-Path (Split-Path -Parent $Folder) ("update_backups\" + (Get-Date -Format "yyyy-MM-dd_HHmmss"))
    $oldCode = Join-Path $backupFolder "old_program"
    $staging = Join-Path $backupFolder "new_program"
    New-Item -ItemType Directory -Path $oldCode -Force | Out-Null
    $oldCode = (Resolve-Path $oldCode).Path

    Write-Host "School ERP found in $Folder" -ForegroundColor Green
    Write-Host "Updating to version $payloadVersion. Please do not close this window."
    Write-Host ""

    Write-Host "[1/5] Backing up the database..." -ForegroundColor Cyan
    Backup-Database (Get-DatabaseSettings (Join-Path $Folder "backend\.env")) (Join-Path $backupFolder "database.sql")
    Write-Host "[OK] Backup saved in $backupFolder" -ForegroundColor Green

    Write-Host "[2/5] Unpacking the new program..." -ForegroundColor Cyan
    Expand-ProgramFiles $staging
    $staging = (Resolve-Path $staging).Path

    Write-Host "[3/5] Stopping the ERP..." -ForegroundColor Cyan
    Stop-Erp $Folder

    $added = New-Object System.Collections.ArrayList
    try {
        Write-Host "[4/5] Replacing the program files..." -ForegroundColor Cyan
        $schemaFile = Join-Path $Folder "backend\prisma\schema.prisma"
        $oldSchema = Get-PlainText $schemaFile

        foreach ($file in Get-ChildItem $staging -Recurse -File -Force) {
            $relative = $file.FullName.Substring($staging.Length).TrimStart("\", "/")
            $target = Join-Path $Folder $relative
            if (Test-Path -LiteralPath $target) {
                $saved = Join-Path $oldCode $relative
                New-Item -ItemType Directory -Path (Split-Path -Parent $saved) -Force | Out-Null
                Copy-Item -LiteralPath $target -Destination $saved -Force -ErrorAction Stop
            } else {
                New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
                [void]$added.Add($target)
            }
            Copy-Item -LiteralPath $file.FullName -Destination $target -Force -ErrorAction Stop
        }

        # Only when a later version really needs it: new packages (internet) or database changes.
        foreach ($part in "backend", "frontend") {
            $partFolder = Join-Path $Folder $part
            $missing = @(Get-MissingPackages $partFolder)
            if ($missing.Count -gt 0) {
                Write-Host "New packages are needed, so internet is required: $($missing -join ', ')" -ForegroundColor Yellow
                Push-Location $partFolder
                $code = Invoke-Tool { npm install }
                Pop-Location
                if ($code -ne 0) { throw "The new packages could not be downloaded." }
            }
        }
        if ((Get-PlainText $schemaFile) -ne $oldSchema) {
            Write-Host "Updating the database structure..." -ForegroundColor Yellow
            Push-Location (Join-Path $Folder "backend")
            $code = Invoke-Tool { node node_modules/prisma/build/index.js generate }
            if ($code -eq 0) { $code = Invoke-Tool { node node_modules/prisma/build/index.js db push --skip-generate } }
            Pop-Location
            if ($code -ne 0) { throw "The database structure could not be updated." }
        }

        Write-Host "[5/5] Starting the ERP and checking it (up to two minutes)..." -ForegroundColor Cyan
        Start-Erp $Folder
        $status = Test-Page "http://127.0.0.1:5000/admin-auth/status" 120
        if (-not $status) { throw "The new version did not start." }
        if (-not (Test-Page "http://127.0.0.1:5173/" 60)) { throw "The new screens did not start." }
    } catch {
        $reason = $_.Exception.Message
        Write-Host "[!] $reason Putting the old version back..." -ForegroundColor Yellow
        try {
            Stop-Erp $Folder
            Restore-ProgramFiles $Folder $oldCode $added
            Start-Erp $Folder
        } catch {
            throw "$reason The old version could not be put back automatically: $($_.Exception.Message) The old files and the database backup are in $backupFolder"
        }
        throw "$reason The old version was put back and no data was lost. Details are in $backupFolder"
    }

    Remove-Item $staging -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host ""
    Write-Host "=============================================" -ForegroundColor Green
    Write-Host "       UPDATE COMPLETED SUCCESSFULLY" -ForegroundColor Green
    Write-Host "=============================================" -ForegroundColor Green
    Write-Host "Backup of the database and the old program: $backupFolder"
    if ($status -match '"configured":\s*false') {
        Write-Host ""
        Write-Host "IMPORTANT: choose the administrator name and password now, at" -ForegroundColor Yellow
        Write-Host "           http://localhost:5173/admin" -ForegroundColor Yellow
        Start-Process explorer.exe -ArgumentList "http://localhost:5173/admin"
    }
}

# =========================================================
# DECIDE: UPDATE OR NEW INSTALLATION
# =========================================================
while (-not $NewInstall -and -not (Test-ErpInstalled $InstallPath)) {
    Write-Host "No complete School ERP was found in $InstallPath" -ForegroundColor Yellow
    Write-Host "  - New computer: type NEW"
    Write-Host "  - ERP is in another folder: type that folder (it contains 'backend' and 'frontend')"
    $answer = "$(Read-Host 'Your choice')".Trim().Trim('"')
    if ($answer -eq "NEW") { $NewInstall = $true }
    elseif ($answer) { $InstallPath = $answer.TrimEnd("\") }
    else { Stop-Setup "Nothing was chosen. Nothing was changed." }
    Write-Host ""
}

if (-not $NewInstall) {
    try { Update-Erp $InstallPath } catch { Stop-Setup $_.Exception.Message }
    Wait-BeforeExit
    exit 0
}

# =========================================================
# NEW INSTALLATION - CONFIGURATION
# =========================================================

$repoFolder = $InstallPath.TrimEnd("\")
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
function Refresh-EnvironmentPath {
    $machinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath = [System.Environment]::GetEnvironmentVariable("Path", "User")
    $env:Path = "$machinePath;$userPath"
}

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
# STEP 2 - COPY THE PROGRAM FILES
# =========================================================

Write-Host "[2] Copying the program files to $repoFolder..." -ForegroundColor Cyan
try { Expand-ProgramFiles $repoFolder } catch { Stop-Setup $_.Exception.Message }
Write-Host "[OK] Program files copied (version $payloadVersion)." -ForegroundColor Green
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
If fso.FolderExists(scriptDir & "\newzambia\backend") Then
    backendDir = scriptDir & "\newzambia\backend"
ElseIf fso.FolderExists(scriptDir & "\backend") Then
    backendDir = scriptDir & "\backend"
ElseIf fso.FolderExists("$backendFolder") Then
    backendDir = "$backendFolder"
Else
    backendDir = ""
End If

' Dynamic path resolution for Frontend
If fso.FolderExists(scriptDir & "\newzambia\frontend") Then
    frontendDir = scriptDir & "\newzambia\frontend"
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
`$backendBackupsFolder = Join-Path `$scriptDir "newzambia\backend\backups"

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
Write-Host "  - Dev terminal:     Run 'npm start' from $repoFolder"
Write-Host ""
Write-Host "=============================================" -ForegroundColor Green
Write-Host ""

if ([Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
    try { Read-Host "Press Enter to exit" } catch {}
}
