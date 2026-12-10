# PDM Client Readiness Checker: entry point.
# Started by Run-PDM-Check.cmd with Windows PowerShell 5.1.
# Diagnose only. This script never changes the system and never asks for a password.

$ErrorActionPreference = 'Stop'
$srcDir = $PSScriptRoot
$rootDir = Split-Path -Parent $srcDir

try {
    $libDir = Join-Path $srcDir 'lib'
    foreach ($f in @(Get-ChildItem -LiteralPath $libDir -Filter '*.ps1' | Sort-Object Name)) {
        . $f.FullName
    }
}
catch {
    Write-Host ''
    Write-Host ('The checker files are damaged or incomplete: ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host 'Extract the whole PDM-Checker folder from the ZIP again, then run Run-PDM-Check.cmd.'
    exit 2
}

function Show-PdmBanner {
    param($Config)
    Write-PdmLine ''
    Write-PdmLine '==============================================='
    Write-PdmLine (' PDM Client Readiness Checker  (version {0})' -f $script:PdmToolVersion)
    Write-PdmLine '==============================================='
    if ($Config) {
        Write-PdmLine (' Vault : {0}' -f $Config.vaultName)
        Write-PdmLine (' Server: {0} ({1})' -f $Config.serverName, $Config.serverIp)
    }
    Write-PdmLine ' This tool only looks. It changes nothing on your computer'
    Write-PdmLine ' and never asks for a password.'
}

function Show-PdmStageSummary {
    param($Session, [int[]]$Stages)
    foreach ($r in @($Session.Results | Where-Object { $Stages -contains $_.Stage })) {
        $color = switch ($r.Status) {
            'PASS' { 'Green' } 'CONFIRMED' { 'Green' } 'WARN' { 'Yellow' }
            'FAIL' { 'Red' } 'UNKNOWN' { 'Magenta' } default { '' }
        }
        Write-PdmLine ('  {0,-4} {1,-9} {2}' -f $r.Id, $r.Status, $r.Name) $color
    }
}

function Save-PdmSessionReport {
    param($Session)
    $folders = @((Join-Path $rootDir 'Reports'), [Environment]::GetFolderPath('Desktop'))
    return (Save-PdmReport -Session $Session -Folders $folders)
}

function Invoke-PdmStageSafely {
    param([string]$Name, [scriptblock]$Body)
    try { & $Body }
    catch {
        Write-PdmLine ''
        Write-PdmLine ('{0} stopped with an error: {1}' -f $Name, $_.Exception.Message) 'Red'
        [void]$Session.Notes.Add(('{0} stopped with an error: {1}' -f $Name, $_.Exception.Message))
    }
}

function Show-PdmVerdict {
    param($Session, [string]$ReportPath)
    $v = Get-PdmVerdict -Results @($Session.Results)
    $color = switch ($v.Verdict) { 'READY' { 'Green' } 'NOT READY' { 'Red' } default { 'Yellow' } }
    Write-PdmLine ''
    Write-PdmLine ('OVERALL VERDICT: {0}' -f $v.Verdict) $color
    foreach ($r in $v.Reasons) { Write-PdmLine ('  - ' + $r) }
    $problems = @($Session.Results | Where-Object { $_.Status -in @('FAIL', 'WARN', 'UNKNOWN') })
    if ($problems.Count -gt 0) {
        Write-PdmLine ''
        Write-PdmLine 'What to do about each problem is in the report.'
    }
    if ($ReportPath) {
        Write-PdmLine ''
        Write-PdmLine 'Report saved to:'
        Write-PdmLine ('  ' + $ReportPath)
        Write-PdmLine ('Please send it (the .txt and the .json file) to {0}.' -f $Session.AdminContact)
    }
}

function Invoke-PdmRun {
    param($Config, $Session, [switch]$Quick)
    $reportPath = $null

    Invoke-PdmStageSafely 'Stage 1' { Invoke-PdmStage1 -Config $Config -Session $Session }
    $reportPath = Save-PdmSessionReport $Session

    Invoke-PdmStageSafely 'Stage 2' { Invoke-PdmStage2 -Config $Config -Session $Session }
    $reportPath = Save-PdmSessionReport $Session

    if (-not $Quick) {
        Invoke-PdmStageSafely 'Stage 3' { Invoke-PdmStage3 -Config $Config -Session $Session }
        $reportPath = Save-PdmSessionReport $Session
        Invoke-PdmStageSafely 'Stage 4' { Invoke-PdmStage4 -Config $Config -Session $Session }
        $reportPath = Save-PdmSessionReport $Session
    }
    Show-PdmVerdict -Session $Session -ReportPath $reportPath
}

# ---- Start ----

if (Test-PdmInsideZip -Path $rootDir) {
    Write-PdmLine ''
    Write-PdmLine 'Extract the whole folder first.' 'Red'
    Write-PdmLine 'This checker is running from inside the ZIP file. In File Explorer,'
    Write-PdmLine 'right-click PDM-Checker.zip, choose "Extract All...", open the'
    Write-PdmLine 'extracted PDM-Checker folder, and double-click Run-PDM-Check.cmd there.'
    exit 3
}

$loaded = Read-PdmConfig -Path (Join-Path $rootDir 'config.json')
if ($null -eq $loaded.Config) {
    Write-PdmLine ''
    Write-PdmLine 'The settings file config.json has a problem:' 'Red'
    foreach ($e in $loaded.Errors) { Write-PdmLine ('  - ' + $e) }
    Write-PdmLine 'This is not something you did wrong. Send this message to your PDM admin.'
    exit 4
}
$Config = $loaded.Config

$Session = New-PdmSession -AdminContact $Config.adminContact `
    -ComputerName ([Environment]::MachineName) -UserName ([Environment]::UserName)

Show-PdmBanner -Config $Config
try {
    while ($true) {
        $choice = Read-PdmChoice -Question 'What would you like to do?' -Options @(
            @{ Key = '1'; Text = 'Full check (recommended): computer, network, login and PDM tests' },
            @{ Key = '2'; Text = 'Quick check: computer and network only (no login needed)' },
            @{ Key = '3'; Text = 'Optional tests: edit and check in, large file transfer' },
            @{ Key = 'Q'; Text = 'Quit' })
        switch ($choice) {
            '1' { Invoke-PdmRun -Config $Config -Session $Session }
            '2' { Invoke-PdmRun -Config $Config -Session $Session -Quick }
            '3' {
                Invoke-PdmStageSafely 'Optional tests' { Invoke-PdmOptionalTests -Config $Config -Session $Session }
                $p = Save-PdmSessionReport $Session
                Show-PdmVerdict -Session $Session -ReportPath $p
            }
            'Q' { return }
        }
    }
}
finally {
    if ($Session.Context['CheckedOut']) {
        Write-PdmLine ''
        Write-PdmLine 'REMINDER: the test file may still be checked out to you.' 'Yellow'
        Write-PdmLine 'In PDM, right-click it and choose Undo Check Out, so others can use it.' 'Yellow'
    }
}
