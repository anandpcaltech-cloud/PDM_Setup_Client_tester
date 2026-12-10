# Stage 1 rules with fake facts, plus a smoke run of the real collectors.
. (Join-Path $PSScriptRoot 'TestKit.ps1')
foreach ($f in (Get-PdmLibFiles)) { . $f }
function Write-PdmLine { param([string]$Text = '', [string]$Color = '') }

function New-Ver { param([int]$Maj, [int]$Min, [int]$PMaj = $Maj, [int]$PMin = $Min)
    [pscustomobject]@{ FileMajor = $Maj; FileMinor = $Min; FileBuild = 0; FilePrivate = 94
        ProductMajor = $PMaj; ProductMinor = $PMin; ProductBuild = 5; Text = ('{0}.{1}.0.94' -f $Maj, $Min) } }

Test-Case 'C1 Windows 10/11 64-bit PASS; 32-bit, old and server FAIL; missing UNKNOWN' {
    $ok = [pscustomobject]@{ Caption = 'Microsoft Windows 11 Pro'; Version = '10.0.26100'; OSArchitecture = 'ARM 64-bit Processor'; ProductType = 1 }
    Assert-Status 'PASS' (Test-PdmC1 $ok)
    $x = $ok.PSObject.Copy(); $x.OSArchitecture = '32-bit'; Assert-Status 'FAIL' (Test-PdmC1 $x)
    $x = $ok.PSObject.Copy(); $x.Version = '6.3.9600'; Assert-Status 'FAIL' (Test-PdmC1 $x)
    $x = $ok.PSObject.Copy(); $x.ProductType = 3; Assert-Status 'FAIL' (Test-PdmC1 $x)
    Assert-Status 'UNKNOWN' (Test-PdmC1 $null)
}

Test-Case 'C2 names x64 and ARM64; both use File Viewer' {
    Assert-Equal 'x64' (Get-PdmArchName 9)
    Assert-Equal 'ARM64' (Get-PdmArchName 12)
    Assert-Match 'other' (Get-PdmArchName 0)
    Assert-Equal 'INFO' (Test-PdmC2 ([pscustomobject]@{ Architecture = 12 })).Status
    Assert-Match 'File Viewer' (Test-PdmC2 ([pscustomobject]@{ Architecture = 12 })).Evidence
    Assert-Match 'File Viewer' (Test-PdmC2 ([pscustomobject]@{ Architecture = 9 })).Evidence
    Assert-Status 'UNKNOWN' (Test-PdmC2 ([pscustomobject]@{ Architecture = $null }))
}

Test-Case 'C3 Parallels detection' {
    Assert-Match '^Yes' (Test-PdmC3 ([pscustomobject]@{ Manufacturer = 'Parallels International GmbH.'; Model = 'x' })).Evidence
    Assert-Match '^Yes' (Test-PdmC3 ([pscustomobject]@{ Manufacturer = 'x'; Model = 'Parallels ARM Virtual Machine' })).Evidence
    Assert-Match '^No' (Test-PdmC3 ([pscustomobject]@{ Manufacturer = 'Dell Inc.'; Model = 'Latitude' })).Evidence
}

Test-Case 'C4 all files PASS, any missing FAIL' {
    $f = [ordered]@{ 'ViewSetup.exe' = $true; 'FileViewer.exe' = $true; 'EdmInterface.dll' = $true }
    Assert-Status 'PASS' (Test-PdmC4 ([pscustomobject]@{ InstallDir = 'C:\P'; DirExists = $true; Files = $f }))
    $f['FileViewer.exe'] = $false
    $r = Test-PdmC4 ([pscustomobject]@{ InstallDir = 'C:\P'; DirExists = $true; Files = $f })
    Assert-Status 'FAIL' $r; Assert-Match 'FileViewer.exe' $r.Evidence
    $none = [ordered]@{ 'ViewSetup.exe' = $false; 'FileViewer.exe' = $false; 'EdmInterface.dll' = $false }
    Assert-Match 'does not exist' (Test-PdmC4 ([pscustomobject]@{ InstallDir = 'C:\P'; DirExists = $false; Files = $none })).Evidence
}

Test-Case 'C4 collector works with a folder with spaces and parentheses' {
    $d = Join-Path $env:TEMP 'pdm c4 (test)'
    [void][System.IO.Directory]::CreateDirectory($d)
    try {
        foreach ($n in 'ViewSetup.exe', 'FileViewer.exe') { [System.IO.File]::WriteAllText((Join-Path $d $n), 'x') }
        $facts = Get-PdmClientFileFacts $d
        Assert-True $facts.DirExists
        Assert-True $facts.Files['ViewSetup.exe']
        Assert-True (-not $facts.Files['EdmInterface.dll'])
        Assert-Status 'FAIL' (Test-PdmC4 $facts)
    }
    finally { Remove-Item -LiteralPath $d -Recurse -Force }
}

Test-Case 'C5 same major PASS (any SP), different major FAIL, unreadable UNKNOWN' {
    Assert-Status 'PASS' (Test-PdmC5 (New-Ver 33 3) 33 'x')
    Assert-Status 'PASS' (Test-PdmC5 (New-Ver 33 0) 33 'x')
    Assert-Status 'FAIL' (Test-PdmC5 (New-Ver 32 5) 33 'x')
    Assert-Status 'UNKNOWN' (Test-PdmC5 $null 33 'x')
}

Test-Case 'C6 release threshold' {
    Assert-Status 'PASS' (Test-PdmC6 ([pscustomobject]@{ Release = 378389 }))
    Assert-Status 'PASS' (Test-PdmC6 ([pscustomobject]@{ Release = 533320 }))
    Assert-Status 'FAIL' (Test-PdmC6 ([pscustomobject]@{ Release = 378388 }))
    Assert-Status 'FAIL' (Test-PdmC6 ([pscustomobject]@{ Release = $null }))
}

Test-Case 'C7 ODBC 17 rules use the product version' {
    $base = @{ KeyExists = $true; Driver = 'C:\x\msodbcsql17.dll'; DllExists = $true; Driver18Key = $false }
    $f = [pscustomobject]($base + @{ Version = (New-Ver 2017 1710 17 10) })
    Assert-Status 'PASS' (Test-PdmC7 $f)
    $f = [pscustomobject]($base + @{ Version = (New-Ver 2017 1730 17 3) })
    Assert-Status 'PASS' (Test-PdmC7 $f)
    $f = [pscustomobject]($base + @{ Version = (New-Ver 2017 172 17 2) })
    Assert-Status 'FAIL' (Test-PdmC7 $f)
    $f = [pscustomobject]($base + @{ Version = (New-Ver 0 0 0 0) })
    Assert-Status 'UNKNOWN' (Test-PdmC7 $f)
    $b2 = $base.Clone(); $b2.DllExists = $false; $b2.Version = $null
    $f = [pscustomobject]$b2
    Assert-Status 'FAIL' (Test-PdmC7 $f)
    $f = [pscustomobject]@{ KeyExists = $false; Driver = $null; DllExists = $false; Version = $null; Driver18Key = $true }
    $r = Test-PdmC7 $f
    Assert-Status 'FAIL' $r; Assert-Match 'Driver 18 is installed' $r.Evidence
}

Test-Case 'C8 WebView2 pv' {
    Assert-Status 'PASS' (Test-PdmC8 @([pscustomobject]@{ Path = 'a'; Pv = $null }, [pscustomobject]@{ Path = 'b'; Pv = '120.0.1' }))
    Assert-Status 'FAIL' (Test-PdmC8 @([pscustomobject]@{ Path = 'a'; Pv = '0.0.0.0' }, [pscustomobject]@{ Path = 'b'; Pv = '' }))
    Assert-Status 'FAIL' (Test-PdmC8 @())
}

Test-Case 'C9 needs x64 and x86; missing WARN' {
    $both = @([pscustomobject]@{ Arch = 'x64'; Installed = 1; Version = 'v14.42' }, [pscustomobject]@{ Arch = 'x86'; Installed = 1; Version = 'v14.40' })
    Assert-Status 'PASS' (Test-PdmC9 $both)
    $r = Test-PdmC9 @([pscustomobject]@{ Arch = 'x64'; Installed = 1; Version = 'v14' }, [pscustomobject]@{ Arch = 'x86'; Installed = 0; Version = 'v14' })
    Assert-Status 'WARN' $r; Assert-Match 'x86' $r.Evidence
    Assert-Status 'WARN' (Test-PdmC9 @())
}

Test-Case 'C10 SOLIDWORKS year rules' {
    $sw = { param($y, $exe, $maj) [pscustomobject]@{ Year = $y; Folder = 'C:\SW'; ExeExists = $exe; Version = $(if ($exe) { New-Ver $maj 3 } else { $null }) } }
    Assert-Status 'INFO' (Test-PdmC10 @() 2025 33)
    Assert-Status 'PASS' (Test-PdmC10 @((& $sw 2025 $true 33)) 2025 33)
    Assert-Status 'PASS' (Test-PdmC10 @((& $sw 2024 $true 32), (& $sw 2025 $true 33)) 2025 33)
    Assert-Status 'FAIL' (Test-PdmC10 @((& $sw 2024 $true 32)) 2025 33)
    Assert-Status 'UNKNOWN' (Test-PdmC10 @((& $sw 2025 $false 0)) 2025 33)
    Assert-Status 'UNKNOWN' (Test-PdmC10 @((& $sw 2025 $true 31)) 2025 33)
}

Test-Case 'C11 answers and not-applicable' {
    $info = New-PdmResult -Id 'C10' -Status 'INFO' -Evidence 'x'
    $pass = New-PdmResult -Id 'C10' -Status 'PASS' -Evidence 'x'
    Assert-Status 'INFO' (Test-PdmC11 $null $info)
    Assert-Status 'CONFIRMED' (Test-PdmC11 '1' $pass)
    Assert-Status 'WARN' (Test-PdmC11 '2' $pass)
    Assert-Equal 'PDM admin' (Test-PdmC11 '3' $pass).Who
    Assert-Status 'WARN' (Test-PdmC11 '4' $pass)
}

Test-Case 'C12 disk space' {
    Assert-Status 'PASS' (Test-PdmC12 ([pscustomobject]@{ Root = 'C:\'; IsReady = $true; FreeBytes = 50GB }))
    Assert-Status 'WARN' (Test-PdmC12 ([pscustomobject]@{ Root = 'C:\'; IsReady = $true; FreeBytes = 4GB }))
    Assert-Status 'UNKNOWN' (Test-PdmC12 ([pscustomobject]@{ Root = 'Q:\'; IsReady = $false; FreeBytes = $null }))
}

# ---- Real collectors on this machine (smoke: no crash, sane shapes) ----

Test-Case 'real collectors run without error on this machine' {
    $os = Get-PdmOsFacts; Assert-Match '^10\.0\.' $os.Version
    $cpu = Get-PdmCpuFacts; Assert-True ($cpu.Architecture -in 9, 12) ('arch ' + $cpu.Architecture)
    [void](Get-PdmComputerFacts)
    [void](Get-PdmNetFacts); [void](Get-PdmOdbcFacts); [void](Get-PdmWebView2Facts); [void](Get-PdmVcFacts)
    [void](Get-PdmSolidworksFacts)
    $d = Get-PdmDiskFacts 'C:\Example'; Assert-True $d.IsReady
}

Test-Case 'Stage 1 runner records C1..C12 once each and never crashes' {
    $cfg = New-TestConfig
    $s = New-PdmSession -AdminContact 'a' -ComputerName 'pc' -UserName 'u'
    function Read-PdmC11Answer { return '4' }
    Invoke-PdmStage1 -Config $cfg -Session $s
    $ids = @($s.Results | ForEach-Object { $_.Id })
    Assert-Equal 'C1,C2,C3,C4,C5,C6,C7,C8,C9,C10,C11,C12' ($ids -join ',')
    foreach ($r in $s.Results) { Assert-Explained $r }
    # The fake install folder does not exist, so C4 fails and C5 is skipped.
    Assert-Equal 'FAIL' ($s.Results | Where-Object Id -eq 'C4').Status
    Assert-Equal 'SKIP' ($s.Results | Where-Object Id -eq 'C5').Status
    Assert-True ($s.Architecture -in 'x64', 'ARM64')
}

Complete-Tests
