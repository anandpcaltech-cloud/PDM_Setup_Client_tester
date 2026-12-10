# Loading and validating config.json. See spec section 3.

$script:PdmConfigKeys = @(
    'serverIp', 'serverName', 'sqlInstance', 'vaultName', 'archivePort', 'sqlPort',
    'sqlBrowserPort', 'attachAccount', 'pdmMajorVersion', 'solidworksYear',
    'pdmInstallDir', 'defaultViewPath', 'testFolder', 'testFile', 'vpnName',
    'vpnAdapterPattern', 'adminContact')

$script:PdmPortKeys = @('archivePort', 'sqlPort', 'sqlBrowserPort')
$script:PdmNumberKeys = @('archivePort', 'sqlPort', 'sqlBrowserPort', 'pdmMajorVersion', 'solidworksYear')

# Keys whose example value must not survive into a real build (spec section 2).
$script:PdmExampleCheckedKeys = @('serverIp', 'serverName', 'vaultName')

function Test-PdmWholeNumber {
    param($Value)
    if ($null -eq $Value) { return $false }
    if ($Value -is [int] -or $Value -is [long]) { return $true }
    if ($Value -is [double] -or $Value -is [decimal]) { return ([math]::Floor($Value) -eq $Value) }
    return $false
}

# Parses and validates config text. Returns an object with Config (or $null)
# and Errors (a list of messages, each naming the key).
function ConvertFrom-PdmConfigJson {
    param([string]$Json)
    $errors = New-Object System.Collections.Generic.List[string]
    $result = [pscustomobject]@{ Config = $null; Errors = $errors }

    if ([string]::IsNullOrWhiteSpace($Json)) {
        $errors.Add('config.json is empty.')
        return $result
    }
    try {
        $raw = $Json | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        $errors.Add('config.json is not valid JSON: ' + $_.Exception.Message)
        return $result
    }
    if ($null -eq $raw -or $raw -isnot [System.Management.Automation.PSCustomObject]) {
        $errors.Add('config.json must contain one JSON object { ... }.')
        return $result
    }

    $names = @($raw.PSObject.Properties | ForEach-Object { $_.Name })
    foreach ($n in $names) {
        if ($n -match 'password') {
            $errors.Add(('Key "{0}": config.json must never hold a password. Remove this key.' -f $n))
        }
    }
    foreach ($k in $script:PdmConfigKeys) {
        if ($names -notcontains $k) { $errors.Add(('Key "{0}" is missing.' -f $k)) }
    }
    if ($errors.Count -gt 0) { return $result }

    foreach ($k in $script:PdmConfigKeys) {
        $v = $raw.$k
        if ($script:PdmNumberKeys -contains $k) {
            if (-not (Test-PdmWholeNumber $v)) {
                $errors.Add(('Key "{0}" must be a whole number without quotes, for example 1433.' -f $k))
                continue
            }
            if ($script:PdmPortKeys -contains $k -and ($v -lt 1 -or $v -gt 65535)) {
                $errors.Add(('Key "{0}" must be a port number from 1 to 65535.' -f $k))
            }
            continue
        }
        if ($v -isnot [string] -or [string]::IsNullOrWhiteSpace($v)) {
            $errors.Add(('Key "{0}" must be a text value in quotes and not empty.' -f $k))
            continue
        }
        if ($v.Contains('\')) {
            $errors.Add(('Key "{0}" must not contain a backslash. Use forward slashes in paths.' -f $k))
        }
        if ($k -ne 'adminContact' -and $v.Trim() -eq 'FILL IN') {
            $errors.Add(('Key "{0}" still says FILL IN.' -f $k))
        }
    }
    if ($errors.Count -gt 0) { return $result }

    if (-not (Test-PdmIPv4 $raw.serverIp)) {
        $errors.Add(('Key "serverIp" must be an IPv4 address such as 192.0.2.10, not "{0}".' -f $raw.serverIp))
    }
    try { [void][regex]::new($raw.vpnAdapterPattern) }
    catch { $errors.Add('Key "vpnAdapterPattern" is not a valid regular expression.') }
    foreach ($k in 'testFolder', 'testFile') {
        $v = $raw.$k
        if ($v.Contains('/') -or $v.Contains(':') -or $v -eq '.' -or $v -eq '..') {
            $errors.Add(('Key "{0}" must be a single name, not a path.' -f $k))
        }
    }
    foreach ($k in 'serverName', 'sqlInstance', 'attachAccount') {
        if ($raw.$k -match '[\s/]') { $errors.Add(('Key "{0}" must not contain spaces or slashes.' -f $k)) }
    }
    if ($errors.Count -gt 0) { return $result }

    $adminContact = $raw.adminContact.Trim()
    if ($adminContact -eq 'FILL IN') { $adminContact = 'your PDM admin' }

    $result.Config = [pscustomobject]@{
        serverIp          = $raw.serverIp
        serverName        = $raw.serverName
        sqlInstance       = $raw.sqlInstance
        vaultName         = $raw.vaultName
        archivePort       = [int]$raw.archivePort
        sqlPort           = [int]$raw.sqlPort
        sqlBrowserPort    = [int]$raw.sqlBrowserPort
        attachAccount     = $raw.attachAccount
        pdmMajorVersion   = [int]$raw.pdmMajorVersion
        solidworksYear    = [int]$raw.solidworksYear
        pdmInstallDir     = (ConvertTo-PdmWindowsPath $raw.pdmInstallDir).TrimEnd('\')
        defaultViewPath   = (ConvertTo-PdmWindowsPath $raw.defaultViewPath).TrimEnd('\')
        testFolder        = $raw.testFolder
        testFile          = $raw.testFile
        vpnName           = $raw.vpnName
        vpnAdapterPattern = $raw.vpnAdapterPattern
        adminContact      = $adminContact
        # Built here so that config.json never needs a backslash.
        dbServer          = $raw.serverName + '\' + $raw.sqlInstance
        attachUser        = $raw.serverName + '\' + $raw.attachAccount
    }
    return $result
}

function Read-PdmConfig {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        $errors = New-Object System.Collections.Generic.List[string]
        $errors.Add(('config.json was not found at {0}.' -f $Path))
        return [pscustomobject]@{ Config = $null; Errors = $errors }
    }
    $text = [System.IO.File]::ReadAllText($Path)
    return (ConvertFrom-PdmConfigJson -Json $text)
}

# Returns the names of keys whose value still equals the example config.
function Get-PdmExampleMatches {
    param($Config, $Example)
    $found = @()
    foreach ($k in $script:PdmExampleCheckedKeys) {
        if ([string]$Config.$k -ieq [string]$Example.$k) { $found += $k }
    }
    return $found
}
