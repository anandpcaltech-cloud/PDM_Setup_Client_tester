# Config, result model, verdict, report and launcher.
. (Join-Path $PSScriptRoot 'TestKit.ps1')
foreach ($f in (Get-PdmLibFiles)) { . $f }

function Write-PdmLine { param([string]$Text = '', [string]$Color = '') }

$goodJson = @'
{
  "serverIp": "192.0.2.44", "serverName": "TESTSRV", "sqlInstance": "TESTINST",
  "vaultName": "Test_Vault", "archivePort": 3030, "sqlPort": 1433, "sqlBrowserPort": 1434,
  "attachAccount": "testattach", "pdmMajorVersion": 33, "solidworksYear": 2025,
  "pdmInstallDir": "C:/Program Files/X", "defaultViewPath": "C:/Test_Vault/",
  "testFolder": "_ReadinessCheck", "testFile": "readiness-test.txt", "vpnName": "Test VPN",
  "vpnAdapterPattern": "AnyConnect", "adminContact": "FILL IN"
}
'@

function Edit-Json {
    param([string]$Key, $Value, [switch]$Remove)
    $o = $goodJson | ConvertFrom-Json
    if ($Remove) { $o.PSObject.Properties.Remove($Key) }
    else { $o | Add-Member -NotePropertyName $Key -NotePropertyValue $Value -Force }
    return ($o | ConvertTo-Json)
}

# ---- Config ----

Test-Case 'good config loads and builds derived values' {
    $r = ConvertFrom-PdmConfigJson $goodJson
    Assert-Equal 0 $r.Errors.Count ($r.Errors -join '; ')
    Assert-Equal 'TESTSRV\TESTINST' $r.Config.dbServer
    Assert-Equal 'TESTSRV\testattach' $r.Config.attachUser
    Assert-Equal 'C:\Program Files\X' $r.Config.pdmInstallDir
    Assert-Equal 'C:\Test_Vault' $r.Config.defaultViewPath
    Assert-Equal 'your PDM admin' $r.Config.adminContact
    Assert-True ($r.Config.archivePort -is [int])
}

Test-Case 'example config file is valid at run time' {
    $r = Read-PdmConfig (Join-Path $script:RepoRoot 'config.example.json')
    Assert-Equal 0 $r.Errors.Count ($r.Errors -join '; ')
}

Test-Case 'missing file' {
    $r = Read-PdmConfig (Join-Path $env:TEMP 'no-such-dir-pdm\config.json')
    Assert-True ($null -eq $r.Config)
    Assert-Match 'not found' $r.Errors[0]
}

Test-Case 'empty and invalid JSON' {
    Assert-Match 'empty' (ConvertFrom-PdmConfigJson '  ').Errors[0]
    Assert-Match 'not valid JSON' (ConvertFrom-PdmConfigJson '{ "serverIp": ').Errors[0]
    Assert-Match 'one JSON object' (ConvertFrom-PdmConfigJson '[1,2]').Errors[0]
}

Test-Case 'missing key is named' {
    $r = ConvertFrom-PdmConfigJson (Edit-Json -Key 'sqlPort' -Remove)
    Assert-True ($null -eq $r.Config)
    Assert-Match '"sqlPort" is missing' ($r.Errors -join ';')
}

Test-Case 'password key rejected' {
    $r = ConvertFrom-PdmConfigJson (Edit-Json -Key 'attachPassword' -Value 'x')
    Assert-True ($null -eq $r.Config)
    Assert-Match 'attachPassword.*never hold a password' ($r.Errors -join ';')
}

Test-Case 'bad IP rejected' {
    foreach ($ip in '192.0.2', '256.1.1.1', 'PDMSERVER', '192.0.2.010', '1.2.3.4.5', '') {
        $r = ConvertFrom-PdmConfigJson (Edit-Json -Key 'serverIp' -Value $ip)
        Assert-True ($null -eq $r.Config) ('accepted IP ' + $ip)
        Assert-Match 'serverIp' ($r.Errors -join ';')
    }
}

Test-Case 'port must be a number' {
    foreach ($v in @('1433', 1433.5, 0, 70000)) {
        $r = ConvertFrom-PdmConfigJson (Edit-Json -Key 'sqlPort' -Value $v)
        Assert-True ($null -eq $r.Config) ('accepted port ' + $v)
        Assert-Match 'sqlPort' ($r.Errors -join ';')
    }
}

Test-Case 'backslash and FILL IN rejected' {
    $r = ConvertFrom-PdmConfigJson (Edit-Json -Key 'pdmInstallDir' -Value 'C:\PDM')
    Assert-Match 'pdmInstallDir.*backslash' ($r.Errors -join ';')
    $r = ConvertFrom-PdmConfigJson (Edit-Json -Key 'vaultName' -Value 'FILL IN')
    Assert-Match 'vaultName.*FILL IN' ($r.Errors -join ';')
}

Test-Case 'bad regex and path-like test names rejected' {
    Assert-Match 'vpnAdapterPattern' ((ConvertFrom-PdmConfigJson (Edit-Json -Key 'vpnAdapterPattern' -Value '([')).Errors -join ';')
    Assert-Match 'testFile' ((ConvertFrom-PdmConfigJson (Edit-Json -Key 'testFile' -Value 'a/b.txt')).Errors -join ';')
    Assert-Match 'testFolder' ((ConvertFrom-PdmConfigJson (Edit-Json -Key 'testFolder' -Value '..')).Errors -join ';')
}

Test-Case 'example-value detection only looks at ip, server and vault' {
    $example = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'config.example.json')) | ConvertFrom-Json
    $c = (ConvertFrom-PdmConfigJson $goodJson).Config
    Assert-Equal 0 @(Get-PdmExampleMatches $c $example).Count
    $c.serverName = $example.serverName.ToLower()
    $m = @(Get-PdmExampleMatches $c $example)
    Assert-Equal 1 $m.Count
    Assert-Equal 'serverName' $m[0]
}

# ---- Results and verdict ----

function New-AllPass {
    $list = New-Object System.Collections.ArrayList
    foreach ($id in $script:PdmRequiredIds) { [void]$list.Add((New-PdmResult -Id $id -Status 'PASS' -Evidence 'ok')) }
    [void]$list.Add((New-PdmResult -Id 'C10' -Status 'INFO' -Evidence 'not installed'))
    return , $list
}

Test-Case 'all required PASS is READY' {
    Assert-Equal 'READY' (Get-PdmVerdict (New-AllPass)).Verdict
}

Test-Case 'CONFIRMED and WARN still READY; INFO ignored' {
    $l = New-AllPass
    Set-PdmResult $l (New-PdmResult -Id 'D2' -Status 'CONFIRMED' -Evidence 'user said')
    Set-PdmResult $l (New-PdmResult -Id 'N1' -Status 'WARN' -Evidence 'no vpn')
    Set-PdmResult $l (New-PdmResult -Id 'C12' -Status 'UNKNOWN' -Evidence 'x')
    Set-PdmResult $l (New-PdmResult -Id 'A4' -Status 'INFO' -Evidence 'x')
    Assert-Equal 'READY' (Get-PdmVerdict $l).Verdict
}

Test-Case 'any FAIL is NOT READY, including non-required N1' {
    $l = New-AllPass
    Set-PdmResult $l (New-PdmResult -Id 'N1' -Status 'FAIL' -Evidence 'x')
    Assert-Equal 'NOT READY' (Get-PdmVerdict $l).Verdict
}

Test-Case 'FAIL beats UNKNOWN' {
    $l = New-AllPass
    Set-PdmResult $l (New-PdmResult -Id 'A1' -Status 'UNKNOWN' -Evidence 'x')
    Set-PdmResult $l (New-PdmResult -Id 'C4' -Status 'FAIL' -Evidence 'x')
    Assert-Equal 'NOT READY' (Get-PdmVerdict $l).Verdict
}

Test-Case 'required SKIP, UNKNOWN or missing is INCOMPLETE' {
    foreach ($s in 'SKIP', 'UNKNOWN', 'INFO') {
        $l = New-AllPass
        Set-PdmResult $l (New-PdmResult -Id 'N4' -Status $s -Evidence 'x')
        $v = Get-PdmVerdict $l
        Assert-Equal 'INCOMPLETE' $v.Verdict $s
        Assert-Match 'N4' ($v.Reasons -join ';')
    }
    $l = New-AllPass
    $l.RemoveAt(0)
    Assert-Equal 'INCOMPLETE' (Get-PdmVerdict $l).Verdict
}

Test-Case 'stages 3 and 4 not done is INCOMPLETE' {
    $l = New-Object System.Collections.ArrayList
    foreach ($r in (New-AllPass)) { if ($r.Stage -le 2) { [void]$l.Add($r) } }
    $v = Get-PdmVerdict $l
    Assert-Equal 'INCOMPLETE' $v.Verdict
    Assert-Match 'A1 .*not run' ($v.Reasons -join ';')
    Assert-Match 'D3 .*not run' ($v.Reasons -join ';')
}

Test-Case 'C10 counts only when not INFO' {
    $l = New-AllPass
    Set-PdmResult $l (New-PdmResult -Id 'C10' -Status 'UNKNOWN' -Evidence 'x')
    Assert-Equal 'INCOMPLETE' (Get-PdmVerdict $l).Verdict
    Set-PdmResult $l (New-PdmResult -Id 'C10' -Status 'PASS' -Evidence 'x')
    Assert-Equal 'READY' (Get-PdmVerdict $l).Verdict
    $l2 = New-Object System.Collections.ArrayList
    foreach ($r in (New-AllPass)) { if ($r.Id -ne 'C10') { [void]$l2.Add($r) } }
    Assert-Equal 'INCOMPLETE' (Get-PdmVerdict $l2).Verdict
}

Test-Case 'Set-PdmResult replaces a re-run' {
    $l = New-Object System.Collections.ArrayList
    Set-PdmResult $l (New-PdmResult -Id 'A1' -Status 'FAIL' -Evidence 'x')
    Set-PdmResult $l (New-PdmResult -Id 'A1' -Status 'PASS' -Evidence 'y')
    Assert-Equal 1 $l.Count
    Assert-Equal 'PASS' $l[0].Status
}

Test-Case 'New-PdmResult rejects unknown status and id; fills explanation defaults' {
    Assert-Throws { New-PdmResult -Id 'C1' -Status 'OK' }
    Assert-Throws { New-PdmResult -Id 'Z9' -Status 'PASS' }
    $r = New-PdmResult -Id 'N2' -Status 'UNKNOWN' -Evidence 'x'
    Assert-Explained $r
}

Test-Case 'a check that throws becomes UNKNOWN with the error text' {
    $r = Invoke-PdmCheck -Id 'C6' -Check { throw 'registry exploded' }
    Assert-Status 'UNKNOWN' $r
    Assert-Match 'registry exploded' $r.Evidence
}

Test-Case 'a check that returns nothing or noise becomes UNKNOWN' {
    Assert-Equal 'UNKNOWN' (Invoke-PdmCheck -Id 'C6' -Check { }).Status
    $r = Invoke-PdmCheck -Id 'C6' -Check { 'stray output'; New-PdmResult -Id 'C6' -Status 'PASS' -Evidence 'ok' }
    Assert-Equal 'PASS' $r.Status
}

Test-Case 'skip says why' {
    $r = New-PdmSkip -Id 'C5' -Because 'C4 failed'
    Assert-Equal 'SKIP' $r.Status
    Assert-Match 'C4 failed' $r.Evidence
}

# ---- Report ----

function New-TestSession {
    $s = New-PdmSession -AdminContact 'admin@example.com' -ComputerName 'LAB PC (1)' -UserName 'student' -Started ([datetime]'2026-12-09T10:11:12')
    $s.Architecture = 'ARM64'
    [void]$s.Results.Add((New-PdmResult -Id 'C1' -Status 'PASS' -Evidence 'Windows 11'))
    [void]$s.Results.Add((New-PdmResult -Id 'N5' -Status 'FAIL' -Evidence 'name not found' -Why 'PDM uses the name' -Fix @('Add a hosts line') -Who 'You' -Retest 'run again'))
    [void]$s.Results.Add((New-PdmResult -Id 'N2' -Status 'FAIL' -Evidence 'no connection' -Why 'needed' -Fix @('Wake server') -Who 'PDM admin' -Retest 'run again'))
    [void]$s.Results.Add((New-PdmResult -Id 'N1' -Status 'WARN' -Evidence 'no vpn' -Why 'x' -Fix @('Connect VPN') -Who 'You' -Retest 'run again'))
    return $s
}

Test-Case 'text report lists problems first, split by who fixes them' {
    $t = Format-PdmReportText (New-TestSession)
    Assert-Match 'OVERALL VERDICT: NOT READY' $t
    $you = $t.IndexOf('PROBLEMS YOU CAN FIX'); $adm = $t.IndexOf('SEND TO PDM ADMIN'); $all = $t.IndexOf('ALL CHECKS')
    Assert-True ($you -gt 0 -and $adm -gt $you -and $all -gt $adm) 'section order'
    $youPart = $t.Substring($you, $adm - $you)
    $admPart = $t.Substring($adm, $all - $adm)
    Assert-Match 'N5' $youPart; Assert-Match 'N1' $youPart
    Assert-True ($youPart -notmatch 'N2 ') 'N2 in you part'
    Assert-Match 'N2' $admPart
    Assert-True ($youPart.IndexOf('[FAIL] N5') -lt $youPart.IndexOf('[WARN] N1')) 'FAIL before WARN'
    $s2 = New-TestSession
    [void]$s2.Results.Add((New-PdmResult -Id 'N3' -Status 'FAIL' -Evidence 'x' -Who 'PDM admin'))
    $t2 = Format-PdmReportText $s2
    Assert-True ($t2.IndexOf('[FAIL] N2') -lt $t2.IndexOf('[FAIL] N3')) 'same status keeps run order'
    Assert-Match '1\. Add a hosts line' $t
    Assert-Match 'Tool version' $t; Assert-Match 'Windows user : student' $t; Assert-Match 'Architecture : ARM64' $t
    Assert-Match 'send this report .* to admin@example.com' $t
}

Test-Case 'json report parses and has every check' {
    $j = ConvertTo-PdmReportJson (New-TestSession) | ConvertFrom-Json
    Assert-Equal 'NOT READY' $j.verdict
    Assert-Equal 4 @($j.checks).Count
    Assert-Equal 'Add a hosts line' @(($j.checks | Where-Object { $_.id -eq 'N5' }).fix)[0]
}

Test-Case 'report saves to a folder with spaces, parentheses and non-ASCII; falls back' {
    $name = 'pdm test (x) ' + [char]0x00E9 + [char]0x4E2D
    $dir = Join-Path $env:TEMP $name
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    try {
        $s = New-TestSession
        $bad = Join-Path $env:TEMP ('pdm-not-a-dir-' + [guid]::NewGuid().ToString('N'))
        [System.IO.File]::WriteAllText($bad, 'file, not folder')
        $p = Save-PdmReport -Session $s -Folders @((Join-Path $bad 'Reports'), $dir)
        Assert-True ([bool]$p) 'no path'
        Assert-True ($p.StartsWith($dir)) ('wrong folder ' + $p)
        Assert-Equal 'PDM-Report-LAB_PC_(1)-20261209-101112.txt' (Split-Path -Leaf $p)
        Assert-True (Test-Path -LiteralPath $s.JsonPath)
        # Saving again replaces the same files.
        [void]$s.Results.Add((New-PdmResult -Id 'C4' -Status 'PASS' -Evidence 'files present'))
        $p2 = Save-PdmReport -Session $s -Folders @($dir)
        Assert-Equal $p $p2
        Assert-Equal 2 @(Get-ChildItem -LiteralPath $dir).Count
        Assert-Match 'C4' ([System.IO.File]::ReadAllText($p2))
        Remove-Item -LiteralPath $bad -Force
    }
    finally { if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force } }
}

# ---- Helpers ----

Test-Case 'IPv4 validation' {
    Assert-True (Test-PdmIPv4 '10.0.0.1')
    Assert-True (Test-PdmIPv4 '255.255.255.255')
    Assert-True (-not (Test-PdmIPv4 '1.2.3'))
    Assert-True (-not (Test-PdmIPv4 $null))
}

Test-Case 'inside-ZIP detection' {
    Assert-True (Test-PdmInsideZip 'C:\Users\a\AppData\Local\Temp\Temp1_PDM-Checker.zip\PDM-Checker')
    Assert-True (Test-PdmInsideZip 'C:\Downloads\PDM-Checker.ZIP\PDM-Checker')
    Assert-True (-not (Test-PdmInsideZip 'C:\Users\a\Downloads\PDM-Checker (1)\PDM-Checker'))
    Assert-True (-not (Test-PdmInsideZip 'C:\zipfiles\PDM-Checker'))
}

Test-Case 'timeout helper returns output, raises errors, and times out' {
    $out = Invoke-PdmWithTimeout -ScriptBlock { param($a) $a * 2 } -ArgumentList @(21) -TimeoutSeconds 5
    Assert-Equal 42 $out[0]
    Assert-Throws { Invoke-PdmWithTimeout -ScriptBlock { Write-Error 'boom' } -TimeoutSeconds 5 }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Assert-Throws { Invoke-PdmWithTimeout -ScriptBlock { Start-Sleep -Seconds 30 } -TimeoutSeconds 1 }
    Assert-True ($sw.Elapsed.TotalSeconds -lt 5) 'timeout too slow'
}

Test-Case 'process helper captures output and kills on timeout' {
    $r = Invoke-PdmProcess -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -Arguments '/c echo hello' -TimeoutSeconds 10
    Assert-Equal $false $r.TimedOut
    Assert-Match 'hello' $r.StdOut
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-PdmProcess -FilePath (Join-Path $env:SystemRoot 'System32\ping.exe') -Arguments '-n 30 127.0.0.1' -TimeoutSeconds 1
    Assert-Equal $true $r.TimedOut
    Assert-True ($sw.Elapsed.TotalSeconds -lt 5) 'kill too slow'
}

# ---- Repository rules ----

Test-Case 'all script, launcher and text files are ASCII only' {
    $files = @(Get-ChildItem -LiteralPath $script:RepoRoot -Recurse -File -Include '*.ps1', '*.cmd', '*.txt', 'README.md' |
            Where-Object { $_.FullName -notmatch '\\(dist|Reports|\.git)\\' })
    Assert-True ($files.Count -gt 5) 'too few files found'
    foreach ($f in $files) {
        $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
        foreach ($b in $bytes) { if ($b -gt 127) { throw ('Non-ASCII byte in ' + $f.FullName) } }
    }
}

Test-Case 'no code ever reads or prompts for a password' {
    $src = Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'src') -Recurse -File -Filter '*.ps1'
    foreach ($f in $src) {
        $t = [System.IO.File]::ReadAllText($f.FullName)
        Assert-True ($t -notmatch 'AsSecureString|Get-Credential|SecureString|ConvertTo-SecureString') ('secure input in ' + $f.Name)
        Assert-True ($t -notmatch '(?i)New-Object\s+-ComObject|EdmVault|EPDM\.Interop') ('COM/PDM API in ' + $f.Name)
    }
}

Complete-Tests
