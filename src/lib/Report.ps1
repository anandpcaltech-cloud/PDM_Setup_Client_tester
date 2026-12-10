# Report writing. See spec section 9. No passwords, no cmdkey secrets,
# no environment dump.

function New-PdmSession {
    param([string]$AdminContact, [string]$ComputerName, [string]$UserName, [datetime]$Started = (Get-Date))
    return [pscustomobject]@{
        ToolVersion  = $script:PdmToolVersion
        Started      = $Started
        ComputerName = $ComputerName
        UserName     = $UserName
        Architecture = 'not checked yet'
        AdminContact = $AdminContact
        Results      = (New-Object System.Collections.ArrayList)
        Notes        = (New-Object System.Collections.ArrayList)
        Context      = @{}
        TextPath     = $null
        JsonPath     = $null
    }
}

function Get-PdmSafeFileName {
    param([string]$Text)
    if (-not $Text) { return 'unknown' }
    $bad = [System.IO.Path]::GetInvalidFileNameChars()
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $Text.ToCharArray()) {
        if ($bad -contains $ch -or [int]$ch -gt 126 -or $ch -eq ' ') { [void]$sb.Append('_') } else { [void]$sb.Append($ch) }
    }
    return $sb.ToString()
}

function Get-PdmReportBaseName {
    param($Session)
    return ('PDM-Report-{0}-{1}' -f (Get-PdmSafeFileName $Session.ComputerName), $Session.Started.ToString('yyyyMMdd-HHmmss'))
}

function Format-PdmProblem {
    param($Result)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(('[{0}] {1} {2}' -f $Result.Status, $Result.Id, $Result.Name))
    $lines.Add(('    What was found: {0}' -f $Result.Evidence))
    if ($Result.Why) { $lines.Add(('    Why it matters: {0}' -f $Result.Why)) }
    if ($Result.Fix -and $Result.Fix.Count -gt 0) {
        $lines.Add(('    What to do ({0} fix this):' -f $(if ($Result.Who -eq 'You') { 'you' } else { 'the PDM admin should' })))
        $n = 1
        foreach ($f in $Result.Fix) { $lines.Add(('      {0}. {1}' -f $n, $f)); $n++ }
    }
    if ($Result.Retest) { $lines.Add(('    How to re-test: {0}' -f $Result.Retest)) }
    return $lines
}

function Format-PdmReportText {
    param($Session)
    $results = @($Session.Results)
    $verdict = Get-PdmVerdict -Results $results
    $out = New-Object System.Collections.Generic.List[string]
    $out.Add('PDM CLIENT READINESS REPORT')
    $out.Add('===========================')
    $out.Add(('Tool version : {0}' -f $Session.ToolVersion))
    $out.Add(('Time         : {0}' -f $Session.Started.ToString('yyyy-MM-dd HH:mm:ss')))
    $out.Add(('Computer     : {0}' -f $Session.ComputerName))
    $out.Add(('Windows user : {0}' -f $Session.UserName))
    $out.Add(('Architecture : {0}' -f $Session.Architecture))
    $out.Add('')
    $out.Add(('OVERALL VERDICT: {0}' -f $verdict.Verdict))
    foreach ($r in $verdict.Reasons) { $out.Add(('  - {0}' -f $r)) }
    $out.Add('')

    # FAIL first, then UNKNOWN, then WARN; within each, the order the checks ran.
    $problems = @()
    foreach ($status in 'FAIL', 'UNKNOWN', 'WARN') {
        $problems += @($results | Where-Object { $_.Status -eq $status })
    }
    $mine = @($problems | Where-Object { $_.Who -eq 'You' })
    $admin = @($problems | Where-Object { $_.Who -ne 'You' })

    $out.Add('PROBLEMS YOU CAN FIX')
    $out.Add('--------------------')
    if ($mine.Count -eq 0) { $out.Add('None.') }
    foreach ($p in $mine) { foreach ($l in (Format-PdmProblem $p)) { $out.Add($l) }; $out.Add('') }
    $out.Add('')
    $out.Add('SEND TO PDM ADMIN')
    $out.Add('-----------------')
    if ($admin.Count -eq 0) { $out.Add('None.') }
    foreach ($p in $admin) { foreach ($l in (Format-PdmProblem $p)) { $out.Add($l) }; $out.Add('') }
    $out.Add('')

    $out.Add('ALL CHECKS')
    $out.Add('----------')
    foreach ($stage in 1..5) {
        $inStage = @($results | Where-Object { $_.Stage -eq $stage })
        if ($inStage.Count -eq 0) { continue }
        $out.Add($script:PdmStageNames[$stage])
        foreach ($r in $inStage) {
            $out.Add(('  {0,-4} {1,-9} {2}' -f $r.Id, $r.Status, $r.Name))
            if ($r.Evidence) { $out.Add(('       {0}' -f $r.Evidence)) }
        }
        $out.Add('')
    }
    if ($Session.Notes.Count -gt 0) {
        $out.Add('NOTES')
        $out.Add('-----')
        foreach ($n in $Session.Notes) { $out.Add(('- {0}' -f $n)) }
        $out.Add('')
    }
    $out.Add(('Please send this report (the .txt and the .json file) to {0}.' -f $Session.AdminContact))
    return ($out -join "`r`n")
}

function ConvertTo-PdmReportJson {
    param($Session)
    $verdict = Get-PdmVerdict -Results @($Session.Results)
    $obj = [ordered]@{
        toolVersion  = $Session.ToolVersion
        time         = $Session.Started.ToString('yyyy-MM-ddTHH:mm:ss')
        computerName = $Session.ComputerName
        windowsUser  = $Session.UserName
        architecture = $Session.Architecture
        verdict      = $verdict.Verdict
        reasons      = @($verdict.Reasons)
        checks       = @($Session.Results | ForEach-Object {
                [ordered]@{
                    id = $_.Id; stage = $_.Stage; name = $_.Name; status = $_.Status
                    evidence = $_.Evidence; why = $_.Why; fix = @($_.Fix); who = $_.Who; retest = $_.Retest
                }
            })
        notes        = @($Session.Notes)
        sendTo       = $Session.AdminContact
    }
    return ($obj | ConvertTo-Json -Depth 6)
}

function Write-PdmTextFile {
    param([string]$Path, [string]$Text)
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding $true))
}

# Writes both report files. Tries the Reports folder first, then the Desktop.
# The file names stay the same for the whole run, so each save replaces the
# previous one. Returns the text report path, or $null if nothing could be written.
function Save-PdmReport {
    param($Session, [string[]]$Folders)
    $base = Get-PdmReportBaseName $Session
    $text = Format-PdmReportText $Session
    $json = ConvertTo-PdmReportJson $Session
    $lastError = $null
    foreach ($folder in $Folders) {
        if (-not $folder) { continue }
        try {
            [void][System.IO.Directory]::CreateDirectory($folder)
            $txtPath = Join-Path $folder ($base + '.txt')
            $jsonPath = Join-Path $folder ($base + '.json')
            Write-PdmTextFile -Path $txtPath -Text $text
            Write-PdmTextFile -Path $jsonPath -Text $json
            $Session.TextPath = $txtPath
            $Session.JsonPath = $jsonPath
            return $txtPath
        }
        catch { $lastError = $_.Exception.Message }
    }
    if ($lastError) { Write-PdmLine ('Could not save the report: ' + $lastError) 'Red' }
    return $null
}
