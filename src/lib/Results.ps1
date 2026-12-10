# Result model and overall verdict. See spec section 4.

$script:PdmStatuses = @('PASS', 'CONFIRMED', 'WARN', 'FAIL', 'SKIP', 'UNKNOWN', 'INFO')

$script:PdmRequiredIds = @(
    'C1', 'C4', 'C5', 'C6', 'C7', 'C8',
    'N2', 'N3', 'N4', 'N5', 'N6',
    'A1', 'A2', 'A3', 'A5',
    'D1', 'D2', 'D3')

$script:PdmCheckInfo = [ordered]@{
    C1  = @{ Stage = 1; Name = 'Windows version' }
    C2  = @{ Stage = 1; Name = 'Processor architecture' }
    C3  = @{ Stage = 1; Name = 'Parallels virtual machine' }
    C4  = @{ Stage = 1; Name = 'PDM client installed' }
    C5  = @{ Stage = 1; Name = 'PDM client version' }
    C6  = @{ Stage = 1; Name = '.NET Framework 4.5 or later' }
    C7  = @{ Stage = 1; Name = 'ODBC Driver 17 for SQL Server' }
    C8  = @{ Stage = 1; Name = 'Microsoft Edge WebView2 Runtime' }
    C9  = @{ Stage = 1; Name = 'Visual C++ 2015-2022 runtimes' }
    C10 = @{ Stage = 1; Name = 'SOLIDWORKS year' }
    C11 = @{ Stage = 1; Name = 'PDM add-in in SOLIDWORKS' }
    C12 = @{ Stage = 1; Name = 'Free disk space for the vault view' }
    N1  = @{ Stage = 2; Name = 'Route to the server (VPN)' }
    N2  = @{ Stage = 2; Name = 'Archive Server connection (TCP)' }
    N3  = @{ Stage = 2; Name = 'SQL Server connection (TCP)' }
    N4  = @{ Stage = 2; Name = 'SQL Browser reply (UDP)' }
    N5  = @{ Stage = 2; Name = 'Server name resolution' }
    N6  = @{ Stage = 2; Name = 'SQL Server connection by name' }
    A1  = @{ Stage = 3; Name = 'Vault view registered' }
    A2  = @{ Stage = 3; Name = 'Vault view points at the right server' }
    A3  = @{ Stage = 3; Name = 'Local vault view folder' }
    A4  = @{ Stage = 3; Name = 'Saved Windows credentials' }
    A5  = @{ Stage = 3; Name = 'Vault login' }
    D1  = @{ Stage = 4; Name = 'Get Latest Version' }
    D2  = @{ Stage = 4; Name = 'Check Out' }
    D3  = @{ Stage = 4; Name = 'Undo Check Out' }
    O1  = @{ Stage = 5; Name = 'Optional: edit and check in' }
    O2  = @{ Stage = 5; Name = 'Optional: large file transfer' }
}

$script:PdmStageNames = @{
    1 = 'Stage 1: computer readiness'
    2 = 'Stage 2: network readiness'
    3 = 'Stage 3: authentication readiness'
    4 = 'Stage 4: PDM functionality'
    5 = 'Optional tests'
}

function Get-PdmDefaultRetest {
    param([int]$Stage)
    switch ($Stage) {
        1 { return 'Run Run-PDM-Check.cmd again and choose the full check.' }
        2 { return 'Run Run-PDM-Check.cmd again. The network checks take under a minute.' }
        default { return 'Run Run-PDM-Check.cmd again and choose the full check.' }
    }
}

# Creates one result. For WARN, FAIL and UNKNOWN the caller should give
# Why, Fix and Who; missing parts get safe defaults so the report is never blank.
function New-PdmResult {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Status,
        [string]$Evidence = '',
        [string]$Why = '',
        [string[]]$Fix = @(),
        [string]$Who = '',
        [string]$Retest = ''
    )
    if ($script:PdmStatuses -notcontains $Status) { throw ('Unknown status: ' + $Status) }
    $info = $script:PdmCheckInfo[$Id]
    if ($null -eq $info) { throw ('Unknown check id: ' + $Id) }
    if ($Status -in @('WARN', 'FAIL', 'UNKNOWN')) {
        if (-not $Why) { $Why = 'The checker could not confirm that this part of PDM will work.' }
        if (-not $Fix -or $Fix.Count -eq 0) {
            $Fix = @('Send the report to your PDM admin.')
            if (-not $Who) { $Who = 'PDM admin' }
        }
        if (-not $Who) { $Who = 'PDM admin' }
        if (-not $Retest) { $Retest = Get-PdmDefaultRetest -Stage $info.Stage }
    }
    return [pscustomobject]@{
        Id       = $Id
        Stage    = $info.Stage
        Name     = $info.Name
        Status   = $Status
        Evidence = $Evidence
        Why      = $Why
        Fix      = @($Fix)
        Who      = $Who
        Retest   = $Retest
    }
}

function New-PdmSkip {
    param([string]$Id, [string]$Because)
    return (New-PdmResult -Id $Id -Status 'SKIP' -Evidence ('Not run because ' + $Because + '.'))
}

# Runs one check. Any error becomes UNKNOWN with the error text, so the run
# always continues (spec section 2).
function Invoke-PdmCheck {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][scriptblock]$Check
    )
    try {
        $r = & $Check
        $r = @($r | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Status'] -and $_.Id -eq $Id })
        if ($r.Count -ne 1) { throw 'The check did not return exactly one result.' }
        return $r[0]
    }
    catch {
        $msg = $_.Exception.Message
        return (New-PdmResult -Id $Id -Status 'UNKNOWN' `
                -Evidence ('The check stopped with an error: ' + $msg) `
                -Why 'The checker could not find out whether this works.' `
                -Fix @('Run the checker again.', 'If the same error appears, send the report to your PDM admin.') `
                -Who 'PDM admin')
    }
}

function Test-PdmRequired {
    param($Result)
    if ($script:PdmRequiredIds -contains $Result.Id) { return $true }
    # C10 counts only when it found SOLIDWORKS or could not tell.
    if ($Result.Id -eq 'C10' -and $Result.Status -ne 'INFO') { return $true }
    return $false
}

# Returns Verdict (READY, NOT READY, INCOMPLETE) and Reasons.
function Get-PdmVerdict {
    param([object[]]$Results)
    $Results = @($Results | Where-Object { $null -ne $_ })
    $reasons = New-Object System.Collections.Generic.List[string]

    $fails = @($Results | Where-Object { $_.Status -eq 'FAIL' })
    if ($fails.Count -gt 0) {
        foreach ($f in $fails) { $reasons.Add(('{0} {1} failed.' -f $f.Id, $f.Name)) }
        return [pscustomobject]@{ Verdict = 'NOT READY'; Reasons = $reasons }
    }

    $ok = @('PASS', 'CONFIRMED', 'WARN')
    foreach ($id in $script:PdmRequiredIds) {
        $r = @($Results | Where-Object { $_.Id -eq $id })
        if ($r.Count -eq 0) {
            $reasons.Add(('{0} {1} was not run.' -f $id, $script:PdmCheckInfo[$id].Name))
        }
        elseif ($ok -notcontains $r[-1].Status) {
            $reasons.Add(('{0} {1} is {2}.' -f $id, $r[-1].Name, $r[-1].Status))
        }
    }
    $c10 = @($Results | Where-Object { $_.Id -eq 'C10' })
    if ($c10.Count -eq 0) {
        $reasons.Add('C10 SOLIDWORKS year was not run.')
    }
    elseif ($c10[-1].Status -ne 'INFO' -and $ok -notcontains $c10[-1].Status) {
        $reasons.Add(('C10 SOLIDWORKS year is {0}.' -f $c10[-1].Status))
    }

    if ($reasons.Count -gt 0) {
        return [pscustomobject]@{ Verdict = 'INCOMPLETE'; Reasons = $reasons }
    }
    return [pscustomobject]@{ Verdict = 'READY'; Reasons = $reasons }
}

# Keeps one result per check id: a re-run replaces the earlier result.
function Set-PdmResult {
    param([System.Collections.ArrayList]$List, $Result)
    for ($i = 0; $i -lt $List.Count; $i++) {
        if ($List[$i].Id -eq $Result.Id) { $List[$i] = $Result; return }
    }
    [void]$List.Add($Result)
}
