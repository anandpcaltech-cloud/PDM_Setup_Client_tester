# Stage 4: PDM functionality. See spec section 8.
# The user does every PDM action. The checker only looks at the test file's
# existence and read-only attribute; it never creates, edits, copies or deletes
# anything in the vault view.
#
# D2 and D3 rest on an UNVERIFIED assumption (spec section 10): PDM keeps
# checked-in files read-only and checked-out files writable. When the attribute
# does not behave that way, the user is asked and the result is CONFIRMED, never PASS.

$script:PdmD1WaitSeconds = 60
$script:PdmD2WaitSeconds = 30
$script:PdmPollMilliseconds = 1000

function Get-PdmTestFileState {
    param([string]$Path)
    try {
        $attr = [System.IO.File]::GetAttributes($Path)
        if (($attr -band [System.IO.FileAttributes]::Directory) -ne 0) {
            return [pscustomobject]@{ Exists = $false; ReadOnly = $null }
        }
        return [pscustomobject]@{ Exists = $true; ReadOnly = (($attr -band [System.IO.FileAttributes]::ReadOnly) -ne 0) }
    }
    catch [System.IO.FileNotFoundException] { return [pscustomobject]@{ Exists = $false; ReadOnly = $null } }
    catch [System.IO.DirectoryNotFoundException] { return [pscustomobject]@{ Exists = $false; ReadOnly = $null } }
}

# Polls the file until $Until returns true or the time is up. Returns the last state.
function Wait-PdmFileState {
    param([string]$Path, [scriptblock]$Until, [int]$TimeoutSeconds)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $state = Get-PdmTestFileState $Path
        if (& $Until $state) { return $state }
        if ($sw.Elapsed.TotalSeconds -ge $TimeoutSeconds) { return $state }
        Start-Sleep -Milliseconds $script:PdmPollMilliseconds
    }
}

# ---- Judges ----

function Test-PdmD1 {
    param([bool]$PreExisted, [bool]$Appeared, [string]$Answer)
    $why = 'Get Latest Version is how you receive files from the vault.'
    if (-not $PreExisted -and $Appeared) {
        return (New-PdmResult -Id 'D1' -Status 'PASS' -Evidence 'The test file was not on this computer before you logged in, and appeared after Get Latest Version.')
    }
    if ($PreExisted) {
        if ($Answer -eq 'Y') {
            return (New-PdmResult -Id 'D1' -Status 'CONFIRMED' -Evidence 'The test file was already on this computer before login, so the checker could not see Get Latest work. You said it finished without an error.')
        }
        return (New-PdmResult -Id 'D1' -Status 'FAIL' -Evidence 'You said Get Latest Version showed an error (the test file was already on this computer before login).' -Why $why `
                -Fix @('Note the exact error message.', 'Send this report and the message to your PDM admin.') -Who 'PDM admin')
    }
    if ($Answer -eq 'E') {
        return (New-PdmResult -Id 'D1' -Status 'FAIL' -Evidence 'The test file did not appear, and you said Get Latest Version showed an error.' -Why $why `
                -Fix @('Note the exact error message.', 'Your PDM user may lack permission for the _ReadinessCheck folder. Send this report to your PDM admin.') -Who 'PDM admin')
    }
    return (New-PdmResult -Id 'D1' -Status 'UNKNOWN' -Evidence 'The test file did not appear, and Get Latest Version was not confirmed.' -Why $why `
            -Fix @('Run the checker again and do Get Latest Version on the test file when asked.', 'If the file never appears, send this report to your PDM admin.') -Who 'You')
}

$script:PdmCheckedOutByOptions = @(
    @{ Key = '1'; Text = 'My name' },
    @{ Key = '2'; Text = 'Someone else''s name' },
    @{ Key = '3'; Text = 'Nobody (empty)' },
    @{ Key = '4'; Text = 'I cannot tell' })

function Test-PdmD2 {
    param($Before, $After, [string]$Answer)
    if ($Before -and $Before.Exists -and $Before.ReadOnly -eq $true -and $After -and $After.Exists -and $After.ReadOnly -eq $false) {
        return (New-PdmResult -Id 'D2' -Status 'PASS' -Evidence 'The test file changed from read-only to writable after Check Out.')
    }
    $obs = ('The read-only attribute did not change as expected (before: {0}, after: {1}).' -f (Format-PdmFileState $Before), (Format-PdmFileState $After))
    $why = 'Check Out lets you change a file and stops others changing it at the same time.'
    switch ($Answer) {
        '1' { return (New-PdmResult -Id 'D2' -Status 'CONFIRMED' -Evidence ($obs + ' You said "Checked Out By" shows your name.')) }
        '2' {
            return (New-PdmResult -Id 'D2' -Status 'UNKNOWN' -Evidence ($obs + ' Someone else has the test file checked out, so this could not be tested.') -Why $why `
                    -Fix @('Wait until the other person checks it in or undoes the check-out, then run the checker again.', 'Or ask your PDM admin to undo that check-out.') -Who 'PDM admin')
        }
        '3' {
            return (New-PdmResult -Id 'D2' -Status 'FAIL' -Evidence ($obs + ' You said nobody has it checked out, so Check Out did not work.') -Why $why `
                    -Fix @('Try Check Out again and note any error message.', 'Your PDM user may lack the Check Out permission. Send this report to your PDM admin.') -Who 'PDM admin')
        }
        default {
            return (New-PdmResult -Id 'D2' -Status 'UNKNOWN' -Evidence ($obs + ' Check Out could not be confirmed.') -Why $why `
                    -Fix @('Run the checker again. In PDM, look at the "Checked Out By" column for the test file when asked.') -Who 'You')
        }
    }
}

function Test-PdmD3 {
    param($D2, $After, [string]$Answer)
    if ($D2.Status -eq 'PASS' -and $After -and $After.Exists -and $After.ReadOnly -eq $true) {
        return (New-PdmResult -Id 'D3' -Status 'PASS' -Evidence 'The test file became read-only again after Undo Check Out.')
    }
    $obs = ('After Undo Check Out the file is {0}.' -f (Format-PdmFileState $After))
    if ($Answer -eq 'Y') {
        return (New-PdmResult -Id 'D3' -Status 'CONFIRMED' -Evidence ($obs + ' You said "Checked Out By" is now empty.'))
    }
    return (New-PdmResult -Id 'D3' -Status 'FAIL' -Evidence ($obs + ' You said the test file is still checked out.') `
            -Why 'A file left checked out blocks everyone else.' `
            -Fix @('In PDM, right-click the test file and choose Undo Check Out.', 'If that fails, send this report to your PDM admin so they can undo it.') -Who 'You')
}

function Format-PdmFileState {
    param($State)
    if ($null -eq $State) { return 'not checked' }
    if (-not $State.Exists) { return 'missing' }
    if ($State.ReadOnly) { return 'read-only' }
    return 'writable'
}

# ---- Instructions ----

function Show-PdmActionSteps {
    param([string]$Arch, [string]$TestFile, [string]$Action)
    $folder = Split-Path -Parent $TestFile
    $name = Split-Path -Leaf $TestFile
    if ($Arch -ne 'ARM64') {
        Write-PdmLine '  In File Explorer (x64):'
        Write-PdmLine ('  1. Go to {0}' -f $folder)
        Write-PdmLine ('  2. Right-click {0}. On Windows 11, choose "Show more options".' -f $name)
        Write-PdmLine ('  3. Choose {0}.' -f $Action)
    }
    if ($Arch -ne 'x64') {
        Write-PdmLine '  In PDM File Viewer (Windows on ARM):'
        Write-PdmLine ('  1. In File Viewer, open the folder {0}' -f $folder)
        Write-PdmLine ('  2. Right-click {0}.' -f $name)
        Write-PdmLine ('  3. Choose {0}.' -f $Action)
    }
}

function Show-PdmUndoReminder {
    Write-PdmLine ''
    Write-PdmLine 'REMINDER: the test file may still be checked out to you.' 'Yellow'
    Write-PdmLine 'In PDM, right-click it and choose Undo Check Out, so others can use it.' 'Yellow'
}

# ---- Stage runner ----

function Invoke-PdmStage4 {
    param($Config, $Session)
    Write-PdmLine ''
    Write-PdmLine $script:PdmStageNames[4] 'Cyan'
    $ctx = $Session.Context

    if ($ctx['StopReason']) {
        foreach ($id in 'D1', 'D2', 'D3') { [void](Add-PdmResult $Session (New-PdmSkip $id $ctx['StopReason'])) }
        return
    }
    $a5 = @($Session.Results | Where-Object { $_.Id -eq 'A5' })
    if ($a5.Count -eq 0 -or $a5[-1].Status -notin @('PASS', 'CONFIRMED') -or -not $ctx['TestFilePath']) {
        $why = if ($a5.Count -eq 0) { 'Stage 3 was not run' } else { 'A5 (vault login) was {0}' -f $a5[-1].Status }
        foreach ($id in 'D1', 'D2', 'D3') { [void](Add-PdmResult $Session (New-PdmSkip $id $why)) }
        return
    }

    $arch = $ctx['Arch']
    $file = $ctx['TestFilePath']
    Write-PdmLine ('  Test file: {0}' -f $file)
    Write-PdmLine '  You do each step in PDM; the checker only watches the file.'

    # D1 Get Latest Version
    $d1 = Add-PdmResult $Session (Invoke-PdmCheck 'D1' {
            Write-PdmLine ''
            Write-PdmLine 'D1: Get Latest Version' 'Cyan'
            Show-PdmActionSteps -Arch $arch -TestFile $file -Action 'Get Latest Version'
            Wait-PdmEnter 'Press Enter when Get Latest Version has finished'
            if ($ctx['TestFilePreExisted']) {
                $ok = Read-PdmYesNo 'The test file was already on this computer. Did Get Latest Version finish without an error?'
                return (Test-PdmD1 -PreExisted $true -Appeared $true -Answer $(if ($ok) { 'Y' } else { 'N' }))
            }
            while ($true) {
                Write-PdmLine ('  Waiting for the file to appear (up to {0} seconds)...' -f $script:PdmD1WaitSeconds)
                $st = Wait-PdmFileState -Path $file -Until { param($s) $s.Exists } -TimeoutSeconds $script:PdmD1WaitSeconds
                if ($st.Exists) { return (Test-PdmD1 -PreExisted $false -Appeared $true -Answer '') }
                $a = Read-PdmChoice -Question 'The test file has not appeared. What happened?' -Options @(
                    @{ Key = 'W'; Text = 'Wait again (I have not finished yet)' },
                    @{ Key = 'E'; Text = 'Get Latest Version showed an error' },
                    @{ Key = 'S'; Text = 'Skip this test' })
                if ($a -ne 'W') { return (Test-PdmD1 -PreExisted $false -Appeared $false -Answer $a) }
            }
        })
    if ($d1.Status -eq 'PASS') {
        [void](Add-PdmResult $Session (New-PdmResult -Id 'A5' -Status 'PASS' -Evidence 'Proven by D1: after you logged in, the test file arrived from the vault.'))
    }
    if ($d1.Status -notin @('PASS', 'CONFIRMED')) {
        foreach ($id in 'D2', 'D3') { [void](Add-PdmResult $Session (New-PdmSkip $id 'D1 (Get Latest Version) did not pass')) }
        return
    }

    # D2 Check Out
    $d2 = Add-PdmResult $Session (Invoke-PdmCheck 'D2' {
            Write-PdmLine ''
            Write-PdmLine 'D2: Check Out' 'Cyan'
            $before = Get-PdmTestFileState $file
            Show-PdmActionSteps -Arch $arch -TestFile $file -Action 'Check Out'
            Write-PdmLine '  Do not change the file. The next step undoes the check-out; if you stop early,' 'Yellow'
            Write-PdmLine '  remember to choose Undo Check Out yourself.' 'Yellow'
            $ctx['CheckedOut'] = $true
            Wait-PdmEnter 'Press Enter when Check Out has finished'
            Write-PdmLine ('  Watching the file (up to {0} seconds)...' -f $script:PdmD2WaitSeconds)
            $after = Wait-PdmFileState -Path $file -Until { param($s) $s.Exists -and $s.ReadOnly -eq $false } -TimeoutSeconds $script:PdmD2WaitSeconds
            $answer = $null
            if (-not ($before.ReadOnly -eq $true -and $after.ReadOnly -eq $false)) {
                Write-PdmLine '  The checker could not see the check-out on the file itself.'
                $answer = Read-PdmChoice -Question 'In PDM, what does "Checked Out By" show for the test file?' -Options $script:PdmCheckedOutByOptions
            }
            Test-PdmD2 $before $after $answer
        })
    if ($d2.Status -notin @('PASS', 'CONFIRMED')) {
        if ($d2.Status -eq 'FAIL' -or ($d2.Evidence -match 'Someone else')) { $ctx['CheckedOut'] = $false }
        [void](Add-PdmResult $Session (New-PdmSkip 'D3' 'D2 (Check Out) did not pass'))
        if ($ctx['CheckedOut']) { Show-PdmUndoReminder }
        return
    }

    # D3 Undo Check Out
    [void](Add-PdmResult $Session (Invoke-PdmCheck 'D3' {
                Write-PdmLine ''
                Write-PdmLine 'D3: Undo Check Out' 'Cyan'
                Show-PdmActionSteps -Arch $arch -TestFile $file -Action 'Undo Check Out'
                Wait-PdmEnter 'Press Enter when Undo Check Out has finished'
                Write-PdmLine ('  Watching the file (up to {0} seconds)...' -f $script:PdmD2WaitSeconds)
                $after = Wait-PdmFileState -Path $file -Until { param($s) $s.Exists -and $s.ReadOnly -eq $true } -TimeoutSeconds $script:PdmD2WaitSeconds
                $answer = $null
                if (-not ($d2.Status -eq 'PASS' -and $after.ReadOnly -eq $true)) {
                    $ok = Read-PdmYesNo 'In PDM, is "Checked Out By" now empty for the test file?'
                    $answer = $(if ($ok) { 'Y' } else { 'N' })
                }
                $r = Test-PdmD3 $d2 $after $answer
                if ($r.Status -in @('PASS', 'CONFIRMED')) { $ctx['CheckedOut'] = $false }
                $r
            }))
    if ($ctx['CheckedOut']) { Show-PdmUndoReminder }
}

# ---- Optional tests (own menu item, off by default) ----

function Test-PdmOptional {
    param([string]$Id, [string]$Answer, [string]$Detail)
    $d = Get-PdmSafeUserText $Detail
    switch ($Answer) {
        '1' {
            $ev = if ($Id -eq 'O1') { 'You said edit and check-in worked.' } else { 'You said the large file transfer finished.' }
            if ($d) { $ev += ' Note: ' + $d }
            return (New-PdmResult -Id $Id -Status 'CONFIRMED' -Evidence $ev)
        }
        '2' {
            $ev = 'You said it showed an error.'
            if ($d) { $ev += ' Message: ' + $d }
            return (New-PdmResult -Id $Id -Status 'FAIL' -Evidence $ev -Why 'You will need this to work on real files.' `
                    -Fix @('Send this report and a screenshot of the error to your PDM admin.') -Who 'PDM admin')
        }
        default { return $null }
    }
}

function Invoke-PdmOptionalTests {
    param($Config, $Session)
    Write-PdmLine ''
    Write-PdmLine 'OPTIONAL TESTS' 'Cyan'
    Write-PdmLine '  These are not needed for a READY result. You do them in PDM and tell the checker what happened.'
    $opts = @(@{ Key = '1'; Text = 'It worked' }, @{ Key = '2'; Text = 'It showed an error' }, @{ Key = '3'; Text = 'Skip' })

    Write-PdmLine ''
    Write-PdmLine 'O1: edit and check in' 'Cyan'
    Write-PdmLine '  1. Pick a file you are allowed to change (ask your PDM admin which folder). Not the readiness test file.'
    Write-PdmLine '  2. Check it out, open it, make a small change, save and close it.'
    Write-PdmLine '  3. Check it in, with a comment such as "readiness check".'
    $a = Read-PdmChoice -Question 'What happened?' -Options $opts
    $detail = $null
    if ($a -eq '2') { Write-PdmLine '  NEVER type a password here.' 'Yellow'; $detail = Read-PdmLine 'Type the error message' }
    $r = Test-PdmOptional 'O1' $a $detail
    if ($r) { [void](Add-PdmResult $Session $r) }
    if ($a -ne '1') { Write-PdmLine '  If the file is still checked out, choose Undo Check Out in PDM.' 'Yellow' }

    Write-PdmLine ''
    Write-PdmLine 'O2: large file transfer' 'Cyan'
    Write-PdmLine '  1. Ask your PDM admin for a 50 to 100 MB file in the vault.'
    Write-PdmLine '  2. Do Get Latest Version on it and note roughly how long it takes.'
    $a = Read-PdmChoice -Question 'What happened?' -Options $opts
    $detail = $null
    if ($a -eq '1') { $detail = Read-PdmLine 'About how many seconds did it take? (press Enter to skip)' }
    elseif ($a -eq '2') { Write-PdmLine '  NEVER type a password here.' 'Yellow'; $detail = Read-PdmLine 'Type the error message' }
    $r = Test-PdmOptional 'O2' $a $detail
    if ($r) { [void](Add-PdmResult $Session $r) }
}
