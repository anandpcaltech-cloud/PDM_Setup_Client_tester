# Build-Zip.ps1 against a temporary copy of the repository with fake configs.
. (Join-Path $PSScriptRoot 'TestKit.ps1')
foreach ($f in (Get-PdmLibFiles)) { . $f }
Add-Type -AssemblyName System.IO.Compression.FileSystem

$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$fakeGood = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'config.example.json'))
$fakeGood = $fakeGood.Replace('192.0.2.10', '198.51.100.7').Replace('"PDMSERVER"', '"FAKESRV"').Replace('Example_Vault', 'Fake_Vault').Replace('"FILL IN"', '"admin@example.com"')

function New-BuildCopy {
    param($ConfigText)
    $root = Join-Path $env:TEMP ('pdm build (t) ' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    [void][System.IO.Directory]::CreateDirectory($root)
    foreach ($i in 'Run-PDM-Check.cmd', 'Build-Zip.cmd', 'Run-Tests.cmd', 'README.md', 'config.example.json') { Copy-Item -LiteralPath (Join-Path $script:RepoRoot $i) -Destination $root }
    foreach ($d in 'src', 'build', 'docs', 'tests') { Copy-Item -LiteralPath (Join-Path $script:RepoRoot $d) -Destination $root -Recurse }
    if ($null -ne $ConfigText) { [System.IO.File]::WriteAllText((Join-Path $root 'config.json'), $ConfigText) }
    return $root
}

function Invoke-Build {
    param([string]$Root)
    $out = & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'build\Build-Zip.ps1') -Root $Root 2>&1 | Out-String
    return [pscustomobject]@{ Code = $LASTEXITCODE; Out = $out }
}

Test-Case 'build stops when config is missing, invalid, FILL IN, or example values' {
    $cases = @(
        @{ Text = $null; Expect = 'missing' },
        @{ Text = '{ "serverIp": '; Expect = 'invalid' },
        @{ Text = $fakeGood.Replace('"admin@example.com"', '"FILL IN"'); Expect = 'FILL IN' },
        @{ Text = $fakeGood.Replace('198.51.100.7', '192.0.2.10'); Expect = 'example value for: serverIp' },
        @{ Text = $fakeGood.Replace('Fake_Vault', 'Example_Vault'); Expect = 'example value for: vaultName' })
    foreach ($c in $cases) {
        $root = New-BuildCopy $c.Text
        try {
            $r = Invoke-Build $root
            Assert-Equal 1 $r.Code ($c.Expect + ': ' + $r.Out)
            Assert-Match 'BUILD STOPPED' $r.Out
            Assert-Match ([regex]::Escape($c.Expect)) $r.Out
            Assert-True (-not (Test-Path -LiteralPath (Join-Path $root 'dist\PDM-Checker.zip'))) 'zip was built'
        }
        finally { Remove-Item -LiteralPath $root -Recurse -Force }
    }
}

Test-Case 'build accepts example ports and versions; ZIP has one folder with only the user files' {
    $root = New-BuildCopy $fakeGood
    try {
        $r = Invoke-Build $root
        Assert-Equal 0 $r.Code $r.Out
        Assert-True ($r.Out -notmatch '198\.51\.100\.7|FAKESRV') 'build printed config values'
        $zip = Join-Path $root 'dist\PDM-Checker.zip'
        $z = [System.IO.Compression.ZipFile]::OpenRead($zip)
        try {
            $names = @($z.Entries | ForEach-Object { $_.FullName })
            foreach ($n in $names) {
                Assert-True ($n.StartsWith('PDM-Checker/')) ('outside top folder: ' + $n)
                Assert-True ($n -notmatch '\\') ('backslash in entry: ' + $n)
                Assert-True ($n -match '^PDM-Checker/(Run-PDM-Check\.cmd|README\.md|config\.json|src/.+)$') ('unexpected entry: ' + $n)
            }
            foreach ($must in 'PDM-Checker/Run-PDM-Check.cmd', 'PDM-Checker/README.md', 'PDM-Checker/config.json', 'PDM-Checker/src/Start-Checks.ps1', 'PDM-Checker/src/lib/Stage4.ps1') {
                Assert-True ($names -contains $must) ('missing ' + $must)
            }
            $cmd = $z.Entries | Where-Object { $_.FullName -eq 'PDM-Checker/Run-PDM-Check.cmd' }
            $reader = New-Object System.IO.StreamReader ($cmd.Open())
            $text = $reader.ReadToEnd(); $reader.Close()
            Assert-True ($text -match "`r`n") 'cmd has no CRLF'
            Assert-True ($text -notmatch "[^`r]`n") 'cmd has bare LF'
        }
        finally { $z.Dispose() }
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $root 'dist\PDM-Checker'))) 'staging folder left behind'
    }
    finally { Remove-Item -LiteralPath $root -Recurse -Force }
}

Test-Case 'extracted ZIP runs from a folder with spaces' {
    $root = New-BuildCopy $fakeGood
    try {
        $r = Invoke-Build $root
        Assert-Equal 0 $r.Code $r.Out
        $dest = Join-Path $root 'extracted here (2)'
        [System.IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $root 'dist\PDM-Checker.zip'), $dest)
        $inFile = Join-Path $root 'input.txt'
        [System.IO.File]::WriteAllText($inFile, "Q`r`n`r`n", [System.Text.Encoding]::ASCII)
        $cmdPath = Join-Path $dest 'PDM-Checker\Run-PDM-Check.cmd'
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = Join-Path $env:SystemRoot 'System32\cmd.exe'
        $psi.Arguments = '/c ""' + $cmdPath + '" < "' + $inFile + '""'
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $out = $p.StandardOutput.ReadToEnd()
        [void]$p.WaitForExit(60000)
        Assert-Match 'Fake_Vault' $out
        Assert-Match 'The checker has finished' $out
        Assert-True ($out -notmatch 'not one of the choices') 'Q not accepted'
    }
    finally { Remove-Item -LiteralPath $root -Recurse -Force }
}


function Invoke-CmdFile {
    param([string]$CmdPath, [string]$Arguments = '')
    $inFile = Join-Path $env:TEMP ('pdm-in-' + [guid]::NewGuid().ToString('N') + '.txt')
    [System.IO.File]::WriteAllText($inFile, "`r`n", [System.Text.Encoding]::ASCII)
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = Join-Path $env:SystemRoot 'System32\cmd.exe'
        $psi.Arguments = '/c ""' + $CmdPath + '" ' + $Arguments + ' < "' + $inFile + '""'
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $out = $p.StandardOutput.ReadToEnd()
        if (-not $p.WaitForExit(240000)) { try { $p.Kill() } catch { }; throw 'cmd did not finish' }
        return [pscustomobject]@{ Code = $p.ExitCode; Out = $out }
    }
    finally { Remove-Item -LiteralPath $inFile -Force -ErrorAction SilentlyContinue }
}

Test-Case 'double-click Build-Zip.cmd builds, or stops with exit code 1, and keeps the window open' {
    $root = New-BuildCopy $fakeGood
    try {
        $r = Invoke-CmdFile (Join-Path $root 'Build-Zip.cmd')
        Assert-Equal 0 $r.Code $r.Out
        Assert-Match 'Built ' $r.Out
        Assert-Match 'Press any key to close' $r.Out
        Assert-True ($r.Out -notmatch 'digitally signed') 'execution policy blocked the script'
        Assert-True (Test-Path -LiteralPath (Join-Path $root 'dist\PDM-Checker.zip'))
        [System.IO.File]::WriteAllText((Join-Path $root 'config.json'), $fakeGood.Replace('"admin@example.com"', '"FILL IN"'))
        $r = Invoke-CmdFile (Join-Path $root 'Build-Zip.cmd')
        Assert-Equal 1 $r.Code $r.Out
        Assert-Match 'BUILD STOPPED' $r.Out
    }
    finally { Remove-Item -LiteralPath $root -Recurse -Force }
}

Test-Case 'Run-Tests.cmd passes its argument through (runs one small test file)' {
    $root = New-BuildCopy $fakeGood
    try {
        [System.IO.File]::WriteAllText((Join-Path $root 'tests\Tiny.Tests.ps1'), ". (Join-Path `$PSScriptRoot 'TestKit.ps1')`r`nTest-Case 'tiny' { Assert-True `$true }`r`nComplete-Tests`r`n")
        $r = Invoke-CmdFile (Join-Path $root 'Run-Tests.cmd') 'Tiny'
        Assert-Equal 0 $r.Code $r.Out
        Assert-Match 'Tiny.Tests.ps1: 1 passed' $r.Out
        Assert-Match 'ALL PASSED \(1 test files\)' $r.Out
    }
    finally { Remove-Item -LiteralPath $root -Recurse -Force }
}
Complete-Tests
