# Runs the real Run-PDM-Check.cmd from awkward folders with typed input.
# Uses a fake config built from documentation-only values.
. (Join-Path $PSScriptRoot 'TestKit.ps1')
foreach ($f in (Get-PdmLibFiles)) { . $f }

function New-LauncherCopy {
    param([string]$FolderName, [switch]$NoSrc, [string]$ConfigText)
    $base = Join-Path $env:TEMP ('pdm-launch-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $dir = Join-Path $base $FolderName
    [void][System.IO.Directory]::CreateDirectory($dir)
    Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'Run-PDM-Check.cmd') -Destination $dir
    if (-not $NoSrc) {
        Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'src') -Destination $dir -Recurse
        if (-not $ConfigText) {
            $ConfigText = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'config.example.json'))
        }
        [System.IO.File]::WriteAllText((Join-Path $dir 'config.json'), $ConfigText)
    }
    return [pscustomobject]@{ Base = $base; Dir = $dir }
}

# Starts the launcher through cmd.exe, types $InputLines, returns the output.
function Invoke-Launcher {
    param([string]$Dir, [string[]]$InputLines, [int]$TimeoutSeconds = 60)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $env:SystemRoot 'System32\cmd.exe'
    $psi.Arguments = '/c "' + (Join-Path $Dir 'Run-PDM-Check.cmd') + '"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    foreach ($l in $InputLines) { $p.StandardInput.WriteLine($l) }
    $p.StandardInput.Close()
    if (-not $p.WaitForExit($TimeoutSeconds * 1000)) {
        try { $p.Kill() } catch { }
        throw 'Launcher did not finish in time'
    }
    return [pscustomobject]@{ ExitCode = $p.ExitCode; Out = $outTask.Result + $errTask.Result }
}

$awkward = 'PDM Checker (copy) ' + [char]0x00E9 + [char]0x00FC + [char]0x4E2D

Test-Case 'launcher starts and quits from a path with spaces, parentheses and non-ASCII' {
    $c = New-LauncherCopy -FolderName $awkward
    try {
        $r = Invoke-Launcher -Dir $c.Dir -InputLines @('Q', '')
        Assert-Match 'PDM Client Readiness Checker' $r.Out
        Assert-Match 'What would you like to do' $r.Out
        Assert-Match 'The checker has finished' $r.Out
        Assert-True ($r.Out -notmatch 'Extract the whole folder') 'wrongly said not extracted'
        Assert-True ($r.Out -notmatch 'damaged or incomplete') 'libs failed to load'
    }
    finally { Remove-Item -LiteralPath $c.Base -Recurse -Force }
}

Test-Case 'launcher alone (opened from inside a ZIP) says extract first and keeps window open' {
    $c = New-LauncherCopy -FolderName 'Temp1_PDM-Checker.zip' -NoSrc
    try {
        $r = Invoke-Launcher -Dir $c.Dir -InputLines @('')
        Assert-Match 'Extract the whole folder first' $r.Out
        Assert-Match 'Press any key to close' $r.Out
    }
    finally { Remove-Item -LiteralPath $c.Base -Recurse -Force }
}

Test-Case 'whole folder inside a Temp*.zip folder says extract first' {
    $c = New-LauncherCopy -FolderName 'Temp1_PDM-Checker.zip\PDM-Checker'
    try {
        $r = Invoke-Launcher -Dir $c.Dir -InputLines @('')
        Assert-Match 'Extract the whole folder first' $r.Out
        Assert-Match 'The checker has finished' $r.Out
    }
    finally { Remove-Item -LiteralPath $c.Base -Recurse -Force }
}

Test-Case 'bad config names the key and stops' {
    $bad = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'config.example.json')).Replace('"sqlPort": 1433', '"sqlPort": "abc"')
    $c = New-LauncherCopy -FolderName 'bad config' -ConfigText $bad
    try {
        $r = Invoke-Launcher -Dir $c.Dir -InputLines @('')
        Assert-Match 'config.json has a problem' $r.Out
        Assert-Match 'sqlPort' $r.Out
        Assert-Match 'The checker has finished' $r.Out
    }
    finally { Remove-Item -LiteralPath $c.Base -Recurse -Force }
}

Test-Case 'a crash still keeps the window open' {
    $c = New-LauncherCopy -FolderName 'crash test'
    try {
        [System.IO.File]::WriteAllText((Join-Path $c.Dir 'src\lib\Zz-Broken.ps1'), 'throw "simulated crash"')
        $r = Invoke-Launcher -Dir $c.Dir -InputLines @('')
        Assert-Match 'simulated crash' $r.Out
        Assert-Match 'The checker has finished' $r.Out
    }
    finally { Remove-Item -LiteralPath $c.Base -Recurse -Force }
}

Test-Case 'end of input stops the menu instead of looping' {
    $c = New-LauncherCopy -FolderName 'eof test'
    try {
        $r = Invoke-Launcher -Dir $c.Dir -InputLines @() -TimeoutSeconds 30
        Assert-Match 'The checker has finished' $r.Out
    }
    finally { Remove-Item -LiteralPath $c.Base -Recurse -Force }
}

Complete-Tests
