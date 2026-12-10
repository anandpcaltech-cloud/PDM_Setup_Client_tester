# Stage 3 rules with fake facts and scripted answers.
. (Join-Path $PSScriptRoot 'TestKit.ps1')
foreach ($f in (Get-PdmLibFiles)) { . $f }
function Write-PdmLine { param([string]$Text = '', [string]$Color = '') }
function Wait-PdmEnter { param([string]$Prompt) }

$cfg = New-TestConfig

function View {
    param([string]$Label = 'HKLM (64-bit)', [hashtable]$Values)
    $v = @{ ServerLoc = '192.0.2.44'; ServerPort = 3030; DbServer = 'testsrv\testinst'; DbName = 'TEST_VAULT'; ShellRoot = 'C:\Test_Vault' }
    if ($Values) { foreach ($k in $Values.Keys) { $v[$k] = $Values[$k] } }
    [pscustomobject]@{ Label = $Label; Path = 'x'; Exists = $true; Values = $v }
}
function Facts { param([object[]]$Views, [bool]$Hkcu = $true) [pscustomobject]@{ Vault = 'Test_Vault'; Views = $Views; HkcuExists = $Hkcu } }
$noView = [pscustomobject]@{ Label = 'HKLM (64-bit)'; Path = 'x'; Exists = $false; Values = @{} }
$resolveToIp = { param($n) @('192.0.2.44') }
$resolveElse = { param($n) @('192.0.2.99') }

Test-Case 'network stop rule covers N2..N6' {
    $ok = @('N1', 'N2', 'N3', 'N4', 'N5', 'N6' | ForEach-Object { New-PdmResult -Id $_ -Status 'PASS' -Evidence 'x' })
    Assert-True ($null -eq (Get-PdmNetworkStop $ok))
    foreach ($id in 'N2', 'N3', 'N4', 'N5', 'N6') {
        $l = @($ok | Where-Object { $_.Id -ne $id }) + @(New-PdmResult -Id $id -Status 'FAIL' -Evidence 'x')
        Assert-Match ('^' + $id) (Get-PdmNetworkStop $l)
    }
    $l = @($ok | Where-Object { $_.Id -ne 'N1' }) + @(New-PdmResult -Id 'N1' -Status 'FAIL' -Evidence 'x')
    Assert-True ($null -eq (Get-PdmNetworkStop $l)) 'N1 must not stop stage 3'
}

Test-Case 'A1 HKLM view PASS, none FAIL; HKCU is information' {
    Assert-Status 'PASS' (Test-PdmA1 (Facts @((View))) $cfg)
    Assert-Match 'No user settings' (Test-PdmA1 (Facts @((View)) $false) $cfg).Evidence
    $r = Test-PdmA1 (Facts @($noView) $true) $cfg
    Assert-Status 'FAIL' $r; Assert-Match '192.0.2.44' ($r.Fix -join ' ')
}

Test-Case 'A2 matching values PASS (case-insensitive)' {
    Assert-Status 'PASS' (Test-PdmA2 (Facts @((View))) $cfg $resolveElse)
}

Test-Case 'A2 each mismatch FAIL with old and expected values' {
    $r = Test-PdmA2 (Facts @((View -Values @{ ServerLoc = '192.0.2.10' }))) $cfg $resolveElse
    Assert-Status 'FAIL' $r; Assert-Match '"192.0.2.10", expected "192.0.2.44"' $r.Evidence
    Assert-Status 'FAIL' (Test-PdmA2 (Facts @((View -Values @{ ServerPort = 3031 }))) $cfg $resolveElse)
    Assert-Status 'FAIL' (Test-PdmA2 (Facts @((View -Values @{ DbServer = 'OTHER\TESTINST' }))) $cfg $resolveElse)
    Assert-Status 'FAIL' (Test-PdmA2 (Facts @((View -Values @{ DbName = 'Other_Vault' }))) $cfg $resolveElse)
}

Test-Case 'A2 ServerLoc name that resolves to IP is WARN; to another IP FAIL' {
    Assert-Status 'WARN' (Test-PdmA2 (Facts @((View -Values @{ ServerLoc = 'TESTSRV' }))) $cfg $resolveToIp)
    Assert-Status 'FAIL' (Test-PdmA2 (Facts @((View -Values @{ ServerLoc = 'TESTSRV' }))) $cfg $resolveElse)
}

Test-Case 'A2 missing values UNKNOWN; worst of two views wins; no view SKIP' {
    Assert-Status 'UNKNOWN' (Test-PdmA2 (Facts @((View -Values @{ DbServer = $null }))) $cfg $resolveElse)
    $r = Test-PdmA2 (Facts @((View), (View -Label 'HKLM (32-bit, WOW6432Node)' -Values @{ ServerLoc = '192.0.2.10' }))) $cfg $resolveElse
    Assert-Status 'FAIL' $r; Assert-Match 'WOW6432Node' $r.Evidence
    Assert-Equal 'SKIP' (Test-PdmA2 (Facts @($noView)) $cfg $resolveElse).Status
}

Test-Case 'A3 folder rules' {
    Assert-Status 'PASS' (Test-PdmA3 'C:\V' $null $true $false $null)
    Assert-Status 'PASS' (Test-PdmA3 'C:\V' 'D:\V' $false $true $null)
    $r = Test-PdmA3 'C:\V' 'D:\V' $false $false 'E:\V'
    Assert-Status 'FAIL' $r; Assert-Match 'D:\\V' $r.Evidence; Assert-Match 'E:\\V' $r.Evidence
}

Test-Case 'A4 lists only server lines and is always INFO' {
    $out = "Currently stored credentials:`r`n`r`n    Target: Domain:target=TESTSRV`r`n    Type: Domain Password`r`n    User: TESTSRV\testattach`r`n`r`n    Target: LegacyGeneric:target=git:https://example.com`r`n    User: someone`r`n    Target: Domain:target=192.0.2.44`r`n"
    $r = Test-PdmA4 ([pscustomobject]@{ TimedOut = $false; ExitCode = 0; StdOut = $out }) $cfg
    Assert-Equal 'INFO' $r.Status
    Assert-Match 'target=TESTSRV' $r.Evidence
    Assert-Match 'target=192.0.2.44' $r.Evidence
    Assert-True ($r.Evidence -notmatch 'example.com|someone') 'unrelated credential leaked into report'
    Assert-Match 'No saved' (Test-PdmA4 ([pscustomobject]@{ TimedOut = $false; ExitCode = 0; StdOut = 'none' }) $cfg).Evidence
    Assert-Equal 'INFO' (Test-PdmA4 ([pscustomobject]@{ TimedOut = $true; ExitCode = $null; StdOut = '' }) $cfg).Status
}

Test-Case 'A4 runs the real cmdkey within its timeout' {
    $p = Invoke-PdmProcess -FilePath (Join-Path ([Environment]::GetFolderPath('System')) 'cmdkey.exe') -Arguments '/list' -TimeoutSeconds 15
    Assert-Equal $false $p.TimedOut
    Assert-Equal 'INFO' (Test-PdmA4 $p $cfg).Status
}

Test-Case 'runas arguments keep the path with spaces in one quoted argument' {
    $a = Get-PdmRunasArguments $cfg
    Assert-Equal '/netonly /user:TESTSRV\testattach "\"C:\Test Program Files (x86)\PDM\ViewSetup.exe\""' $a
}

Test-Case 'A5 answers map to statuses; typed text is cleaned' {
    Assert-Status 'CONFIRMED' (Test-PdmA5 '1' $null $cfg)
    foreach ($k in '2', '3', '4', '5', '6', '7') { Assert-Status 'FAIL' (Test-PdmA5 $k 'x' $cfg) $k }
    Assert-Status 'UNKNOWN' (Test-PdmA5 '8' $null $cfg)
    $r = Test-PdmA5 '7' ("Error`t42 " + [char]0x00E9 + ('z' * 400)) $cfg
    Assert-Match '^Login did not work. Message you typed: Error\?42 \?z+\.\.\.$' $r.Evidence
    Assert-True ($r.Evidence.Length -lt 400)
}


Test-Case 'x64 and ARM64 both get File Viewer steps, never File Explorer' {
    $script:shown = New-Object System.Collections.Generic.List[string]
    function Write-PdmLine { param([string]$Text = '', [string]$Color = '') $script:shown.Add($Text) }
    foreach ($arch in 'x64', 'ARM64', $null) {
        $script:shown.Clear()
        Show-PdmLoginGuide -Config $cfg -Arch $arch -ViewPath 'C:\Test_Vault'
        Show-PdmActionSteps -Arch $arch -TestFile 'C:\Test_Vault\_ReadinessCheck\readiness-test.txt' -Action 'Check Out'
        $all = $script:shown -join "`n"
        Assert-Match 'File Viewer' $all ([string]$arch)
        Assert-True ($all -notmatch 'Show more options') ('Explorer menu text for ' + $arch)
        Assert-True ($all -notmatch 'Open File Explorer|In File Explorer') ('Explorer steps for ' + $arch)
    }
}
Test-Case 'Stage 3 runner: network FAIL skips stages 3 and 4' {
    $s = New-PdmSession -AdminContact 'a' -ComputerName 'pc' -UserName 'u'
    [void]$s.Results.Add((New-PdmResult -Id 'N6' -Status 'FAIL' -Evidence 'x'))
    Invoke-PdmStage3 -Config $cfg -Session $s
    foreach ($id in 'A1', 'A2', 'A3', 'A4', 'A5', 'D1', 'D2', 'D3') {
        $r = $s.Results | Where-Object Id -eq $id
        Assert-Equal 'SKIP' $r.Status $id
        Assert-Match 'N6' $r.Evidence
    }
}

Test-Case 'Stage 3 runner: no view, decline attach, no folder: A5 skipped' {
    $script:yesNo = New-Object System.Collections.Queue
    $script:yesNo.Enqueue($false)
    function Read-PdmYesNo { param($Question) return $script:yesNo.Dequeue() }
    function Read-PdmLine { param($Prompt) return '' }
    $c = New-TestConfig
    $c.vaultName = 'No_Such_Vault_' + [guid]::NewGuid().ToString('N')
    $c.defaultViewPath = 'C:\No_Such_View_' + [guid]::NewGuid().ToString('N')
    $s = New-PdmSession -AdminContact 'a' -ComputerName 'pc' -UserName 'u'
    Invoke-PdmStage3 -Config $c -Session $s
    Assert-Equal 'FAIL' ($s.Results | Where-Object Id -eq 'A1').Status
    Assert-Equal 'SKIP' ($s.Results | Where-Object Id -eq 'A2').Status
    Assert-Equal 'FAIL' ($s.Results | Where-Object Id -eq 'A3').Status
    Assert-Equal 'INFO' ($s.Results | Where-Object Id -eq 'A4').Status
    Assert-Equal 'SKIP' ($s.Results | Where-Object Id -eq 'A5').Status
    Assert-Equal 0 $script:yesNo.Count
}

Test-Case 'Stage 3 runner: user-given folder, login answer recorded, test file state recorded first' {
    $view = Join-Path $env:TEMP ('pdm view (a3) ' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    [void][System.IO.Directory]::CreateDirectory((Join-Path $view '_ReadinessCheck'))
    try {
        [System.IO.File]::WriteAllText((Join-Path $view '_ReadinessCheck\readiness-test.txt'), 'x')
        $script:yesNo = New-Object System.Collections.Queue
        foreach ($a in $false, $false) { $script:yesNo.Enqueue($a) }
        function Read-PdmYesNo { param($Question) if ($script:yesNo.Count) { return $script:yesNo.Dequeue() } return $false }
        function Read-PdmLine { param($Prompt) return ('"' + $view + '\"') }
        function Read-PdmChoice { param($Question, $Options) return '1' }
        function Get-PdmVaultRegFacts { param($Vault) return (Facts @((View))) }
        $c = New-TestConfig
        $c.defaultViewPath = 'C:\No_Such_View_x'
        $s = New-PdmSession -AdminContact 'a' -ComputerName 'pc' -UserName 'u'
        $s.Context['Arch'] = 'x64'
        Invoke-PdmStage3 -Config $c -Session $s
        Assert-Equal 'PASS' ($s.Results | Where-Object Id -eq 'A1').Status
        Assert-Equal 'PASS' ($s.Results | Where-Object Id -eq 'A2').Status
        Assert-Equal 'PASS' ($s.Results | Where-Object Id -eq 'A3').Status
        Assert-Equal $view $s.Context['ViewPath']
        Assert-Equal $true $s.Context['TestFilePreExisted']
        Assert-Equal 'CONFIRMED' ($s.Results | Where-Object Id -eq 'A5').Status
    }
    finally { Remove-Item -LiteralPath $view -Recurse -Force }
}

Complete-Tests
