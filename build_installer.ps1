# =========================================================
# Makes the single file for the school computer:
#     dist\zambia_install.ps1
# It holds the installer/updater and the whole program, so the
# school computer does not need GitHub.
#
# Run from this folder:  powershell -ExecutionPolicy Bypass -File .\build_installer.ps1
# Only committed files are packed, so commit your changes first.
# =========================================================
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

if (git status --porcelain -- backend frontend zambia_install.ps1 package.json package-lock.json) {
    throw "There are uncommitted changes. Commit them first, then run this again."
}

# School data, old logs and one-time debug scripts must never reach the school computer.
$files = git ls-files -- backend frontend package.json package-lock.json LICENSE | Where-Object {
    $_ -notmatch '^backend/[^/]+\.(txt|log)$' -and
    $_ -notmatch '\.bak$' -and
    $_ -ne 'backend/session_store.json' -and
    ($_ -notmatch '^backend/[^/]+\.js$' -or $_ -in 'backend/server.js', 'backend/setup.js', 'backend/seed_admin.js')
}

Add-Type -AssemblyName System.IO.Compression
$memory = New-Object IO.MemoryStream
$zip = New-Object IO.Compression.ZipArchive($memory, [IO.Compression.ZipArchiveMode]::Create, $true)
foreach ($file in $files) {
    $entry = $zip.CreateEntry($file, [IO.Compression.CompressionLevel]::Optimal)
    $stream = $entry.Open()
    $bytes = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot $file))
    $stream.Write($bytes, 0, $bytes.Length)
    $stream.Dispose()
}
$zip.Dispose()

$version = "$(git log -1 --format=%cd --date=format:%Y-%m-%d) ($(git rev-parse --short HEAD))"
$base64 = [Convert]::ToBase64String($memory.ToArray(), [Base64FormattingOptions]::InsertLineBreaks) -replace "`r", ""

$script = [IO.File]::ReadAllText((Join-Path $PSScriptRoot "zambia_install.ps1")) -replace "`r", ""
$emptyPayload = "`$payload = @'`n'@"
$emptyVersion = '$payloadVersion = "source"'
if (-not $script.Contains($emptyPayload) -or -not $script.Contains($emptyVersion)) { throw "zambia_install.ps1 has no place for the program files." }
$script = $script.Replace($emptyVersion, "`$payloadVersion = `"$version`"").Replace($emptyPayload, "`$payload = @'`n$base64`n'@")

New-Item -ItemType Directory -Path dist -Force | Out-Null
$output = Join-Path $PSScriptRoot "dist/zambia_install.ps1"
[IO.File]::WriteAllText($output, ($script -replace "`n", "`r`n"), [Text.Encoding]::ASCII)
Write-Host "Created $output (version $version, $(@($files).Count) files)"
