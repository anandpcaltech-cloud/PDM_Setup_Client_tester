# Builds dist\PDM-Checker.zip for users. See spec section 2.
# Usage: powershell.exe -NoProfile -ExecutionPolicy Bypass -File build\Build-Zip.ps1
#
# Stops if config.json is missing or invalid, still contains "FILL IN", or if
# serverIp, serverName or vaultName still equal the example values.
# Never prints config values.

param([string]$Root = (Split-Path -Parent $PSScriptRoot))

$ErrorActionPreference = 'Stop'

function Stop-Build {
    param([string]$Message)
    Write-Host ('BUILD STOPPED: ' + $Message) -ForegroundColor Red
    exit 1
}

foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $Root 'src\lib') -Filter '*.ps1' | Sort-Object Name)) { . $f.FullName }

# ---- Check config.json ----
$configPath = Join-Path $Root 'config.json'
if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) { Stop-Build 'config.json is missing. Copy config.example.json to config.json and fill it in.' }
$configText = [System.IO.File]::ReadAllText($configPath)
if ($configText -match 'FILL IN') { Stop-Build 'config.json still contains "FILL IN". Fill in every value, including adminContact.' }
$loaded = ConvertFrom-PdmConfigJson -Json $configText
if ($null -eq $loaded.Config) { Stop-Build ('config.json is invalid: ' + ($loaded.Errors -join ' ')) }
$example = [System.IO.File]::ReadAllText((Join-Path $Root 'config.example.json')) | ConvertFrom-Json
$same = @(Get-PdmExampleMatches $loaded.Config $example)
if ($same.Count -gt 0) { Stop-Build ('config.json still has the example value for: ' + ($same -join ', ')) }

# ---- Stage the user folder ----
$dist = Join-Path $Root 'dist'
$stage = Join-Path $dist 'PDM-Checker'
$zip = Join-Path $dist 'PDM-Checker.zip'
if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
[void][System.IO.Directory]::CreateDirectory($stage)

$items = @('Run-PDM-Check.cmd', 'README.txt', 'config.json')
foreach ($i in $items) {
    $p = Join-Path $Root $i
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { Stop-Build ($i + ' is missing.') }
    Copy-Item -LiteralPath $p -Destination $stage
}
Copy-Item -LiteralPath (Join-Path $Root 'src') -Destination $stage -Recurse

# Text files: ASCII only (spec section 2) and CRLF line ends (cmd.exe needs them).
foreach ($f in @(Get-ChildItem -LiteralPath $stage -Recurse -File)) {
    if ($f.Extension -notin @('.ps1', '.cmd', '.txt', '.json')) { Stop-Build ('Unexpected file in the package: ' + $f.FullName) }
    $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
    foreach ($b in $bytes) { if ($b -gt 127) { Stop-Build ('Non-ASCII character in ' + $f.Name) } }
    $text = [System.Text.Encoding]::ASCII.GetString($bytes)
    $text = ($text -replace "`r`n", "`n") -replace "`n", "`r`n"
    [System.IO.File]::WriteAllText($f.FullName, $text, [System.Text.Encoding]::ASCII)
}

# ---- Zip with one top folder and forward-slash entry names ----
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$fs = [System.IO.File]::Open($zip, [System.IO.FileMode]::CreateNew)
try {
    $archive = New-Object System.IO.Compression.ZipArchive ($fs, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($f in @(Get-ChildItem -LiteralPath $stage -Recurse -File | Sort-Object FullName)) {
            $rel = 'PDM-Checker/' + $f.FullName.Substring($stage.Length + 1).Replace('\', '/')
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $f.FullName, $rel)
        }
    }
    finally { $archive.Dispose() }
}
finally { $fs.Dispose() }
Remove-Item -LiteralPath $stage -Recurse -Force

Write-Host ('Built ' + $zip) -ForegroundColor Green
$read = [System.IO.Compression.ZipFile]::OpenRead($zip)
try { foreach ($e in $read.Entries) { Write-Host ('  ' + $e.FullName) } }
finally { $read.Dispose() }
exit 0
