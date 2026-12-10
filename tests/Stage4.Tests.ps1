# Stage 4 rules, file watching, and the runner with a scripted file and answers.
. (Join-Path $PSScriptRoot 'TestKit.ps1')
foreach ($f in (Get-PdmLibFiles)) { . $f }
function Write-PdmLine { param([string]$Text = '', [string]$Color = '') }
function Wait-PdmEnter { param([string]$Prompt) }
$script:PdmD1WaitSeconds = 1
$script:PdmD2WaitSeconds = 1
$script:PdmPollMilliseconds = 50

function St { param($exists, $ro) [pscustomobject]@{ Exists = $exists; ReadOnly = $ro } }

Test-Case 'file state reads existence and read-only on a real temp file (path with spaces)' {
    $d = Join-Path $env:TEMP ('pdm d (x) ' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    [void][System.IO.Directory]::CreateDirectory($d)
    $p = Join-Path $d 'readiness-test.txt'
    try {
        Assert-Equal $false (Get-PdmTestFileState $p).Exists
        Assert-Equal $false (Get-PdmTestFileState (Join-Path $d 'nofolder\x.txt')).Exists
        Assert-Equal $false (Get-PdmTestFileState $d).Exists
        [System.IO.File]::WriteAllText($p, 'x')
        Assert-Equal $false (Get-PdmTestFileState $p).ReadOnly
        [System.IO.File]::SetAttributes($p, [System.IO.FileAttributes]::ReadOnly)
        $s = Get-PdmTestFileState $p
        Assert-True $s.Exists; Assert-True $s.ReadOnly
    }
    finally {
        if (Test-Path -LiteralPath $p) { [System.IO.File]::SetAttributes($p, [System.IO.FileAttributes]::Normal) }
        Remove-Item -LiteralPath $d -Recurse -Force
    }
}

Test-Case 'D1 rules' {
    Assert-Status 'PASS' (Test-PdmD1 $false $true '')
    Assert-Status 'CONFIRMED' (Test-PdmD1 $true $true 'Y')
    Assert-Status 'FAIL' (Test-PdmD1 $true $true 'N')
    Assert-Status 'FAIL' (Test-PdmD1 $false $false 'E')
    Assert-Status 'UNKNOWN' (Test-PdmD1 $false $false 'S')
}

Test-Case 'D2 rules: attribute flip PASS; otherwise ask, never PASS' {
    Assert-Status 'PASS' (Test-PdmD2 (St $true $true) (St $true $false) $null)
    Assert-Status 'CONFIRMED' (Test-PdmD2 (St $true $false) (St $true $false) '1')
    Assert-Status 'UNKNOWN' (Test-PdmD2 (St $true $true) (St $true $true) '2')
    Assert-Match 'Someone else' (Test-PdmD2 (St $true $true) (St $true $true) '2').Evidence
    Assert-Status 'FAIL' (Test-PdmD2 (St $true $true) (St $true $true) '3')
    Assert-Status 'UNKNOWN' (Test-PdmD2 (St $true $true) (St $true $true) '4')
    foreach ($a in '1', '2', '3', '4') { Assert-True ((Test-PdmD2 (St $true $false) (St $true $false) $a).Status -ne 'PASS') }
}

Test-Case 'D3 rules: PASS only after an attribute-proven D2' {
    $d2p = New-PdmResult -Id 'D2' -Status 'PASS' -Evidence 'x'
    $d2c = New-PdmResult -Id 'D2' -Status 'CONFIRMED' -Evidence 'x'
    Assert-Status 'PASS' (Test-PdmD3 $d2p (St $true $true) $null)
    Assert-Status 'CONFIRMED' (Test-PdmD3 $d2c (St $true $true) 'Y')
    Assert-Status 'FAIL' (Test-PdmD3 $d2p (St $true $false) 'N')
}

Test-Case 'optional tests' {
    Assert-Status 'CONFIRMED' (Test-PdmOptional 'O1' '1' '')
    Assert-Match 'Note: 12' (Test-PdmOptional 'O2' '1' '12').Evidence
    Assert-Status 'FAIL' (Test-PdmOptional 'O2' '2' 'timeout')
    Assert-True ($null -eq (Test-PdmOptional 'O1' '3' ''))
    $l = New-Object System.Collections.ArrayList
    foreach ($id in $script:PdmRequiredIds) { [void]$l.Add((New-PdmResult -Id $id -Status 'PASS' -Evidence 'ok')) }
    [void]$l.Add((New-PdmResult -Id 'C10' -Status 'INFO' -Evidence 'x'))
    [void]$l.Add((Test-PdmOptional 'O1' '1' ''))
    Assert-Equal 'READY' (Get-PdmVerdict $l).Verdict
}

# ---- Runner with a scripted file ----

function New-Stage4Session {
    param([bool]$PreExisted, [string]$A5 = 'CONFIRMED')
    $s = New-PdmSession -AdminContact 'a' -ComputerName 'pc' -UserName 'u'
    [void]$s.Results.Add((New-PdmResult -Id 'A5' -Status $A5 -Evidence 'x'))
    $s.Context['Arch'] = 'ARM64'
    $s.Context['TestFilePath'] = 'C:\Test_Vault\_ReadinessCheck\readiness-test.txt'
    $s.Context['TestFilePreExisted'] = $PreExisted
    return $s
}

# Each call returns the next state; the last one repeats.
function Set-FileScript { param([object[]]$States) $script:fileStates = New-Object System.Collections.Queue; foreach ($x in $States) { $script:fileStates.Enqueue($x) }; $script:lastState = $States[-1] }
function Get-PdmTestFileState { param($Path) if ($script:fileStates.Count) { $script:lastState = $script:fileStates.Dequeue() }; return $script:lastState }
function Set-Answers { param([object[]]$A) $script:answers = New-Object System.Collections.Queue; foreach ($x in $A) { $script:answers.Enqueue($x) } }
function Read-PdmChoice { param($Question, $Options) return $script:answers.Dequeue() }
function Read-PdmYesNo { param($Question) return $script:answers.Dequeue() }
function Statuses { param($s) (@('A5', 'D1', 'D2', 'D3') | ForEach-Object { $id = $_; ($s.Results | Where-Object Id -eq $id).Status }) -join ',' }

$cfg = New-TestConfig

Test-Case 'happy path: file appears, flips writable, flips back; A5 becomes PASS' {
    $s = New-Stage4Session $false
    Set-FileScript @((St $false $null), (St $true $true), (St $true $true), (St $true $false), (St $true $true))
    Set-Answers @()
    Invoke-PdmStage4 -Config $cfg -Session $s
    Assert-Equal 'PASS,PASS,PASS,PASS' (Statuses $s)
    Assert-Equal $false $s.Context['CheckedOut']
}

Test-Case 'file already existed: D1 asks; A5 stays CONFIRMED' {
    $s = New-Stage4Session $true
    Set-FileScript @((St $true $true), (St $true $false), (St $true $true))
    Set-Answers @($true)
    Invoke-PdmStage4 -Config $cfg -Session $s
    Assert-Equal 'CONFIRMED,CONFIRMED,PASS,PASS' (Statuses $s)
}

Test-Case 'file never appears: wait again, then error -> D1 FAIL, D2/D3 SKIP' {
    $s = New-Stage4Session $false
    Set-FileScript @((St $false $null))
    Set-Answers @('W', 'E')
    Invoke-PdmStage4 -Config $cfg -Session $s
    Assert-Equal 'CONFIRMED,FAIL,SKIP,SKIP' (Statuses $s)
    Assert-Equal 0 $script:answers.Count
}

Test-Case 'attribute does not change: user says checked out to me, then empty -> CONFIRMED, never PASS' {
    $s = New-Stage4Session $false
    Set-FileScript @((St $false $null), (St $true $false))
    Set-Answers @('1', $true)
    Invoke-PdmStage4 -Config $cfg -Session $s
    Assert-Equal 'PASS,PASS,CONFIRMED,CONFIRMED' (Statuses $s)
    Assert-Equal $false $s.Context['CheckedOut']
}

Test-Case 'someone else has it checked out: D2 UNKNOWN, D3 SKIP, no reminder state' {
    $s = New-Stage4Session $false
    Set-FileScript @((St $false $null), (St $true $true))
    Set-Answers @('2')
    Invoke-PdmStage4 -Config $cfg -Session $s
    Assert-Equal 'PASS,PASS,UNKNOWN,SKIP' (Statuses $s)
    Assert-Equal $false $s.Context['CheckedOut']
}

Test-Case 'undo not done: D3 FAIL and the reminder state stays on' {
    $s = New-Stage4Session $false
    Set-FileScript @((St $false $null), (St $true $true), (St $true $true), (St $true $false))
    Set-Answers @($false)
    Invoke-PdmStage4 -Config $cfg -Session $s
    Assert-Equal 'PASS,PASS,PASS,FAIL' (Statuses $s)
    Assert-Equal $true $s.Context['CheckedOut']
}

Test-Case 'login failed or network stop: D1..D3 SKIP with the reason' {
    $s = New-Stage4Session $false 'FAIL'
    Invoke-PdmStage4 -Config $cfg -Session $s
    Assert-Match 'A5' ($s.Results | Where-Object Id -eq 'D1').Evidence
    Assert-Equal 'FAIL,SKIP,SKIP,SKIP' (Statuses $s)
    $s = New-Stage4Session $false
    $s.Context['StopReason'] = 'N3 (SQL) failed'
    Invoke-PdmStage4 -Config $cfg -Session $s
    Assert-Match 'N3' ($s.Results | Where-Object Id -eq 'D2').Evidence
}

Test-Case 'a crash inside D1 becomes UNKNOWN and the stage goes on safely' {
    $s = New-Stage4Session $false
    function Wait-PdmFileState { throw 'disk vanished' }
    Invoke-PdmStage4 -Config $cfg -Session $s
    $d1 = $s.Results | Where-Object Id -eq 'D1'
    Assert-Status 'UNKNOWN' $d1; Assert-Match 'disk vanished' $d1.Evidence
    Assert-Equal 'SKIP' ($s.Results | Where-Object Id -eq 'D2').Status
}

Complete-Tests
