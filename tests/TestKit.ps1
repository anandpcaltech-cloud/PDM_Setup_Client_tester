# Minimal test helpers. No modules. Each *.Tests.ps1 file dot-sources this,
# defines its tests with Test-Case, and ends with Complete-Tests.

$ErrorActionPreference = 'Stop'
$script:TkPassed = 0
$script:TkFailed = New-Object System.Collections.Generic.List[string]
$script:RepoRoot = Split-Path -Parent $PSScriptRoot

# Use at script level:  foreach ($f in (Get-PdmLibFiles)) { . $f }
function Get-PdmLibFiles {
    return @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'src\lib') -Filter '*.ps1' |
            Sort-Object Name | ForEach-Object { $_.FullName })
}

function Test-Case {
    param([string]$Name, [scriptblock]$Body)
    try {
        & $Body
        $script:TkPassed++
    }
    catch {
        $script:TkFailed.Add(('{0}: {1}' -f $Name, $_.Exception.Message))
    }
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Message = '')
    if (-not ($Expected -eq $Actual)) {
        throw ('Expected [{0}] but got [{1}]. {2}' -f $Expected, $Actual, $Message)
    }
}

function Assert-True {
    param($Condition, [string]$Message = 'Condition was false')
    if (-not $Condition) { throw $Message }
}

function Assert-Match {
    param([string]$Pattern, [string]$Actual, [string]$Message = '')
    if ($Actual -notmatch $Pattern) { throw ('[{0}] does not match /{1}/. {2}' -f $Actual, $Pattern, $Message) }
}

function Assert-Throws {
    param([scriptblock]$Body, [string]$Message = 'Expected an error')
    $threw = $false
    try { & $Body } catch { $threw = $true }
    if (-not $threw) { throw $Message }
}

# Every WARN, FAIL and UNKNOWN must explain itself (spec section 4).
function Assert-Explained {
    param($Result)
    if ($Result.Status -in @('WARN', 'FAIL', 'UNKNOWN')) {
        Assert-True ([bool]$Result.Evidence) ('{0} {1} has no evidence' -f $Result.Id, $Result.Status)
        Assert-True ([bool]$Result.Why) ('{0} {1} has no why' -f $Result.Id, $Result.Status)
        Assert-True (@($Result.Fix).Count -gt 0) ('{0} {1} has no fix steps' -f $Result.Id, $Result.Status)
        Assert-True ($Result.Who -in @('You', 'PDM admin')) ('{0} {1} has who [{2}]' -f $Result.Id, $Result.Status, $Result.Who)
        Assert-True ([bool]$Result.Retest) ('{0} {1} has no re-test' -f $Result.Id, $Result.Status)
    }
}

function Assert-Status {
    param([string]$Expected, $Result, [string]$Message = '')
    Assert-Equal $Expected $Result.Status ('{0} {1} Evidence: {2}' -f $Result.Id, $Message, $Result.Evidence)
    Assert-Explained $Result
}

# Fake config with documentation-only values (RFC 5737 address). Never real values.
function New-TestConfig {
    $json = @'
{
  "serverIp": "192.0.2.44",
  "serverName": "TESTSRV",
  "sqlInstance": "TESTINST",
  "vaultName": "Test_Vault",
  "archivePort": 3030,
  "sqlPort": 1433,
  "sqlBrowserPort": 1434,
  "attachAccount": "testattach",
  "pdmMajorVersion": 33,
  "solidworksYear": 2025,
  "pdmInstallDir": "C:/Test Program Files (x86)/PDM",
  "defaultViewPath": "C:/Test_Vault",
  "testFolder": "_ReadinessCheck",
  "testFile": "readiness-test.txt",
  "vpnName": "Test VPN",
  "vpnAdapterPattern": "AnyConnect|Cisco Secure Client",
  "adminContact": "admin@example.com"
}
'@
    return (ConvertFrom-PdmConfigJson -Json $json).Config
}

function Complete-Tests {
    $name = Split-Path -Leaf $MyInvocation.PSCommandPath
    foreach ($f in $script:TkFailed) { Write-Host ('  FAIL ' + $f) -ForegroundColor Red }
    Write-Host ('{0}: {1} passed, {2} failed' -f $name, $script:TkPassed, $script:TkFailed.Count)
    exit $script:TkFailed.Count
}
