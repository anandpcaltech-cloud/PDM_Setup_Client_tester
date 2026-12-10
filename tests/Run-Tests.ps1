# Runs every tests\*.Tests.ps1 in its own Windows PowerShell 5.1 process.
# Usage: powershell.exe -NoProfile -ExecutionPolicy Bypass -File tests\Run-Tests.ps1 [filter]

param([string]$Filter = '*')

$ErrorActionPreference = 'Stop'
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$files = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter ('{0}.Tests.ps1' -f $Filter) | Sort-Object Name)
$failedFiles = 0
foreach ($f in $files) {
    & $ps -NoProfile -ExecutionPolicy Bypass -File $f.FullName
    if ($LASTEXITCODE -ne 0) { $failedFiles++ }
}
Write-Host ''
if ($failedFiles -eq 0) {
    Write-Host ('ALL PASSED ({0} test files)' -f $files.Count) -ForegroundColor Green
}
else {
    Write-Host ('{0} of {1} test files had failures' -f $failedFiles, $files.Count) -ForegroundColor Red
}
exit $failedFiles
