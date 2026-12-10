# Stage 1: computer readiness. See spec section 5.
# Get-* functions collect facts (read only). Test-* functions judge facts and
# never touch the system, so they can be tested with fake input.

$script:PdmWebView2Guid = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
$script:PdmMinNetRelease = 378389
$script:PdmMinFreeBytes = 5GB

# Records a result in the session and prints one line about it.
function Add-PdmResult {
    param($Session, $Result)
    Set-PdmResult -List $Session.Results -Result $Result
    $color = switch ($Result.Status) {
        'PASS' { 'Green' } 'CONFIRMED' { 'Green' } 'WARN' { 'Yellow' }
        'FAIL' { 'Red' } 'UNKNOWN' { 'Magenta' } default { '' }
    }
    Write-PdmLine ('  {0,-4} {1,-9} {2}' -f $Result.Id, $Result.Status, $Result.Name) $color
    return $Result
}

function Get-PdmCim {
    param([string]$Class)
    return @(Get-CimInstance -ClassName $Class -OperationTimeoutSec 20 -ErrorAction Stop)
}

# ---- C1 Windows version ----

function Get-PdmOsFacts {
    $os = (Get-PdmCim 'Win32_OperatingSystem')[0]
    return [pscustomobject]@{
        Caption        = [string]$os.Caption
        Version        = [string]$os.Version
        BuildNumber    = [string]$os.BuildNumber
        OSArchitecture = [string]$os.OSArchitecture
        ProductType    = $os.ProductType
    }
}

function Test-PdmC1 {
    param($Facts)
    if (-not $Facts -or -not $Facts.Version) {
        return (New-PdmResult -Id 'C1' -Status 'UNKNOWN' -Evidence 'Windows did not report its version.' `
                -Why 'The PDM client needs 64-bit Windows 10 or 11.' `
                -Fix @('Open Settings > System > About and note "Edition" and "System type".', 'Send that and this report to your PDM admin.') -Who 'PDM admin')
    }
    $evidence = ('{0}, version {1}, {2}' -f $Facts.Caption, $Facts.Version, $Facts.OSArchitecture)
    $is10 = $Facts.Version -match '^10\.0\.'
    $is64 = $Facts.OSArchitecture -match '64'
    $isWorkstation = ([int]$Facts.ProductType -eq 1)
    if ($is10 -and $is64 -and $isWorkstation) {
        return (New-PdmResult -Id 'C1' -Status 'PASS' -Evidence $evidence)
    }
    $problem = @()
    if (-not $is10) { $problem += 'not Windows 10 or 11' }
    if (-not $is64) { $problem += 'not 64-bit' }
    if (-not $isWorkstation) { $problem += 'a server edition of Windows' }
    return (New-PdmResult -Id 'C1' -Status 'FAIL' -Evidence ($evidence + ' (' + ($problem -join ', ') + ')') `
            -Why 'The PDM 2025 client runs only on 64-bit Windows 10 or Windows 11.' `
            -Fix @('Use a computer with 64-bit Windows 10 or 11.', 'On a Mac, use Windows 11 on ARM in Parallels.') -Who 'You')
}

# ---- C2 Architecture, C3 Parallels ----

function Get-PdmCpuFacts {
    return [pscustomobject]@{ Architecture = (Get-PdmCim 'Win32_Processor')[0].Architecture }
}

function Get-PdmArchName {
    param($Code)
    if ($null -eq $Code) { return $null }
    switch ([int]$Code) {
        9 { return 'x64' }
        12 { return 'ARM64' }
        default { return ('other (code {0})' -f $Code) }
    }
}

function Test-PdmC2 {
    param($Facts)
    $name = Get-PdmArchName $Facts.Architecture
    if (-not $name) {
        return (New-PdmResult -Id 'C2' -Status 'UNKNOWN' -Evidence 'Windows did not report the processor type.' `
                -Why 'It is recorded in the report; x64 and ARM64 are the supported types.' `
                -Fix @('Nothing to do now. Both sets of instructions will be shown.') -Who 'You')
    }
    $note = switch ($name) {
        'x64' { 'Supported. PDM File Viewer is used for the login and PDM tests.' }
        'ARM64' { 'Supported (workaround). PDM File Viewer is used for the login and PDM tests; File Explorer has no PDM menus on ARM.' }
        default { 'Not a supported processor type for the PDM client.' }
    }
    return (New-PdmResult -Id 'C2' -Status 'INFO' -Evidence ('{0}. {1}' -f $name, $note))
}

function Get-PdmComputerFacts {
    $cs = (Get-PdmCim 'Win32_ComputerSystem')[0]
    return [pscustomobject]@{ Manufacturer = [string]$cs.Manufacturer; Model = [string]$cs.Model }
}

function Test-PdmC3 {
    param($Facts)
    $isParallels = ($Facts.Manufacturer -match 'Parallels' -or $Facts.Model -match 'Parallels')
    $text = if ($isParallels) { 'Yes, this is a Parallels virtual machine' } else { 'No, not a Parallels virtual machine' }
    return (New-PdmResult -Id 'C3' -Status 'INFO' -Evidence ('{0} ({1} / {2}).' -f $text, $Facts.Manufacturer, $Facts.Model))
}

# ---- C4 PDM client files, C5 version ----

$script:PdmClientFiles = @('ViewSetup.exe', 'FileViewer.exe', 'EdmInterface.dll')

function Get-PdmClientFileFacts {
    param([string]$InstallDir)
    $files = [ordered]@{}
    foreach ($n in $script:PdmClientFiles) {
        $files[$n] = [bool](Test-Path -LiteralPath (Join-Path $InstallDir $n) -PathType Leaf)
    }
    return [pscustomobject]@{
        InstallDir = $InstallDir
        DirExists  = [bool](Test-Path -LiteralPath $InstallDir -PathType Container)
        Files      = $files
    }
}

function Test-PdmC4 {
    param($Facts)
    $missing = @($Facts.Files.Keys | Where-Object { -not $Facts.Files[$_] })
    if ($missing.Count -eq 0) {
        return (New-PdmResult -Id 'C4' -Status 'PASS' -Evidence ('Found {0} in {1}.' -f ($script:PdmClientFiles -join ', '), $Facts.InstallDir))
    }
    $ev = if (-not $Facts.DirExists) { 'The folder {0} does not exist.' -f $Facts.InstallDir }
    else { 'Missing from {0}: {1}.' -f $Facts.InstallDir, ($missing -join ', ') }
    return (New-PdmResult -Id 'C4' -Status 'FAIL' -Evidence $ev `
            -Why 'Without these files the PDM client cannot attach to or open the vault.' `
            -Fix @('Get the SOLIDWORKS PDM 2025 client installer from your PDM admin.',
            'Install the PDM client (choose PDM Standard when asked), then restart Windows.',
            'If PDM is installed in a different folder, tell your PDM admin so the checker settings can be fixed.') `
            -Who 'You')
}

function Test-PdmC5 {
    param($Version, [int]$ExpectedMajor, [string]$Path)
    if ($null -eq $Version) {
        return (New-PdmResult -Id 'C5' -Status 'UNKNOWN' -Evidence ('Could not read the version of {0}.' -f $Path) `
                -Why 'The PDM client must be the same major version as the server.' `
                -Fix @('Reinstall the PDM client from the installer your PDM admin gives you.') -Who 'You')
    }
    $ev = ('EdmInterface.dll version {0} (major {1}, service pack {2}); the server needs major {3}.' -f $Version.Text, $Version.FileMajor, $Version.FileMinor, $ExpectedMajor)
    if ($Version.FileMajor -eq $ExpectedMajor) {
        return (New-PdmResult -Id 'C5' -Status 'PASS' -Evidence $ev)
    }
    return (New-PdmResult -Id 'C5' -Status 'FAIL' -Evidence $ev `
            -Why 'A PDM client from a different year cannot work with this vault server.' `
            -Fix @('Uninstall this PDM client (Settings > Apps).', 'Install the PDM client version your PDM admin gives you, then restart Windows.') `
            -Who 'You')
}

# ---- C6 .NET Framework ----

function Get-PdmNetFacts {
    return [pscustomobject]@{
        Release = Get-PdmRegValue 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' 'Release'
    }
}

function Test-PdmC6 {
    param($Facts)
    if ($null -ne $Facts.Release -and [int]$Facts.Release -ge $script:PdmMinNetRelease) {
        return (New-PdmResult -Id 'C6' -Status 'PASS' -Evidence ('.NET Framework 4 Release value {0} (4.5 or later is {1}+).' -f $Facts.Release, $script:PdmMinNetRelease))
    }
    $ev = if ($null -eq $Facts.Release) { '.NET Framework 4.5 or later was not found.' }
    else { '.NET Framework 4 Release value {0} is older than 4.5 ({1}).' -f $Facts.Release, $script:PdmMinNetRelease }
    return (New-PdmResult -Id 'C6' -Status 'FAIL' -Evidence $ev `
            -Why 'The PDM client needs .NET Framework 4.5 or later.' `
            -Fix @('Run Windows Update and install all updates.', 'Or install .NET Framework 4.8 from microsoft.com, then restart Windows.') `
            -Who 'You')
}

# ---- C7 ODBC Driver 17 ----

$script:PdmOdbc17Key = 'HKLM:\SOFTWARE\ODBC\ODBCINST.INI\ODBC Driver 17 for SQL Server'
$script:PdmOdbc18Key = 'HKLM:\SOFTWARE\ODBC\ODBCINST.INI\ODBC Driver 18 for SQL Server'

function Get-PdmOdbcFacts {
    $keyExists = Test-PdmRegKey $script:PdmOdbc17Key
    $driver = $null; $ver = $null; $dllExists = $false
    if ($keyExists) {
        $driver = Get-PdmRegValue $script:PdmOdbc17Key 'Driver'
        if ($driver) {
            $driver = [Environment]::ExpandEnvironmentVariables([string]$driver)
            $dllExists = [bool](Test-Path -LiteralPath $driver -PathType Leaf)
            if ($dllExists) { $ver = Get-PdmFileVersion $driver }
        }
    }
    return [pscustomobject]@{
        KeyExists   = $keyExists
        Driver      = $driver
        DllExists   = $dllExists
        Version     = $ver
        Driver18Key = (Test-PdmRegKey $script:PdmOdbc18Key)
    }
}

function Test-PdmC7 {
    param($Facts)
    $fix = @('Download "Microsoft ODBC Driver 17 for SQL Server" (x64) from microsoft.com.',
        'Install it. Driver 18 does not replace it: PDM needs Driver 17.',
        'Restart Windows.')
    $why = 'The PDM client uses ODBC Driver 17 to reach the vault database.'
    if (-not $Facts.KeyExists) {
        $ev = 'ODBC Driver 17 for SQL Server is not installed.'
        if ($Facts.Driver18Key) { $ev += ' Driver 18 is installed, but PDM needs Driver 17.' }
        return (New-PdmResult -Id 'C7' -Status 'FAIL' -Evidence $ev -Why $why -Fix $fix -Who 'You')
    }
    if (-not $Facts.DllExists) {
        return (New-PdmResult -Id 'C7' -Status 'FAIL' -Evidence ('ODBC Driver 17 is registered but its file is missing: {0}' -f $Facts.Driver) -Why $why -Fix $fix -Who 'You')
    }
    $v = $Facts.Version
    if ($null -eq $v -or $v.ProductMajor -eq 0) {
        return (New-PdmResult -Id 'C7' -Status 'UNKNOWN' -Evidence ('Could not read the version of {0}.' -f $Facts.Driver) -Why $why -Fix $fix -Who 'You')
    }
    $pv = [version]('{0}.{1}' -f $v.ProductMajor, $v.ProductMinor)
    $ev = ('ODBC Driver 17 version {0}.{1}.{2} ({3}).' -f $v.ProductMajor, $v.ProductMinor, $v.ProductBuild, $Facts.Driver)
    if ($v.ProductMajor -eq 17 -and $pv -ge [version]'17.3') {
        return (New-PdmResult -Id 'C7' -Status 'PASS' -Evidence $ev)
    }
    return (New-PdmResult -Id 'C7' -Status 'FAIL' -Evidence ($ev + ' PDM needs 17.3 or later.') -Why $why -Fix $fix -Who 'You')
}

# ---- C8 WebView2 ----

function Get-PdmWebView2Facts {
    $paths = @(
        ('HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\' + $script:PdmWebView2Guid),
        ('HKCU:\Software\Microsoft\EdgeUpdate\Clients\' + $script:PdmWebView2Guid))
    $found = @()
    foreach ($p in $paths) {
        $found += [pscustomobject]@{ Path = $p; Pv = (Get-PdmRegValue $p 'pv') }
    }
    return $found
}

function Test-PdmC8 {
    param([object[]]$Facts)
    foreach ($f in @($Facts)) {
        $pv = [string]$f.Pv
        if ($pv -and $pv -ne '0.0.0.0') {
            return (New-PdmResult -Id 'C8' -Status 'PASS' -Evidence ('WebView2 Runtime version {0}.' -f $pv))
        }
    }
    return (New-PdmResult -Id 'C8' -Status 'FAIL' -Evidence 'Microsoft Edge WebView2 Runtime was not found.' `
            -Why 'Parts of the PDM 2025 client window need the WebView2 Runtime.' `
            -Fix @('Download the "Evergreen Standalone Installer" for Microsoft Edge WebView2 Runtime from microsoft.com.', 'Install it, then run the checker again.') `
            -Who 'You')
}

# ---- C9 Visual C++ runtimes ----

function Get-PdmVcFacts {
    $found = @()
    foreach ($root in 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\VisualStudio\14.0\VC\Runtimes') {
        foreach ($k in @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue)) {
            $p = 'Registry::' + $k.Name
            $found += [pscustomobject]@{
                Arch      = $k.PSChildName.ToLowerInvariant()
                Installed = Get-PdmRegValue $p 'Installed'
                Version   = Get-PdmRegValue $p 'Version'
            }
        }
    }
    return $found
}

function Test-PdmC9 {
    param([object[]]$Facts)
    $have = @{}
    foreach ($f in @($Facts)) {
        if ($f.Installed -eq 1 -and -not $have.ContainsKey($f.Arch)) { $have[$f.Arch] = [string]$f.Version }
    }
    $missing = @('x64', 'x86' | Where-Object { -not $have.ContainsKey($_) })
    $ev = (@('x64', 'x86', 'arm64' | Where-Object { $have.ContainsKey($_) } | ForEach-Object { '{0} {1}' -f $_, $have[$_] }) -join ', ')
    if ($missing.Count -eq 0) {
        return (New-PdmResult -Id 'C9' -Status 'PASS' -Evidence ('Installed: ' + $ev + '.'))
    }
    if (-not $ev) { $ev = 'none' }
    return (New-PdmResult -Id 'C9' -Status 'WARN' -Evidence ('Missing: {0}. Installed: {1}.' -f ($missing -join ' and '), $ev) `
            -Why 'PDM and SOLIDWORKS programs need the Visual C++ 2015-2022 runtimes; some parts may not start without them.' `
            -Fix @('Download "Microsoft Visual C++ Redistributable" (latest supported, 2015-2022) from microsoft.com, both the x64 and the x86 file.', 'Install both, then restart Windows.') `
            -Who 'You')
}

# ---- C10 SOLIDWORKS year ----

function Get-PdmSolidworksFacts {
    $found = @()
    $keys = @(Get-ChildItem -LiteralPath 'HKLM:\SOFTWARE\SolidWorks' -ErrorAction SilentlyContinue |
            Where-Object { $_.PSChildName -match '^SOLIDWORKS (\d{4})$' })
    foreach ($k in $keys) {
        [void]($k.PSChildName -match '^SOLIDWORKS (\d{4})$')
        $year = [int]$Matches[1]
        $folder = Get-PdmRegValue ('Registry::' + $k.Name + '\Setup') 'SolidWorks Folder'
        $exe = $null; $exeExists = $false; $ver = $null
        if ($folder) {
            $exe = Join-Path ([string]$folder) 'SLDWORKS.exe'
            $exeExists = [bool](Test-Path -LiteralPath $exe -PathType Leaf)
            if ($exeExists) { $ver = Get-PdmFileVersion $exe }
        }
        $found += [pscustomobject]@{ Year = $year; Folder = $folder; ExeExists = $exeExists; Version = $ver }
    }
    return $found
}

function Test-PdmC10 {
    param([object[]]$Facts, [int]$ExpectedYear, [int]$ExpectedMajor)
    $Facts = @($Facts | Where-Object { $null -ne $_ })
    if ($Facts.Count -eq 0) {
        return (New-PdmResult -Id 'C10' -Status 'INFO' -Evidence 'SOLIDWORKS is not installed. The PDM client can still be used through PDM File Viewer.')
    }
    $installed = @($Facts | Where-Object { $_.ExeExists })
    $desc = (@($Facts | ForEach-Object {
                if ($_.ExeExists) { 'SOLIDWORKS {0} (SLDWORKS.exe {1})' -f $_.Year, $_.Version.Text }
                else { 'SOLIDWORKS {0} registry entries without SLDWORKS.exe' -f $_.Year }
            }) -join '; ')
    $fixYear = @(('Install SOLIDWORKS {0}, the same year as the PDM client.' -f $ExpectedYear),
        'Ask your PDM admin or lab manager for the installer and licence.')
    if ($installed.Count -eq 0) {
        return (New-PdmResult -Id 'C10' -Status 'UNKNOWN' -Evidence ('Found ' + $desc + '. It may be left over from an uninstall.') `
                -Why 'PDM Standard works only with SOLIDWORKS of the same year.' `
                -Fix @('If you use SOLIDWORKS, open it and check Help > About SOLIDWORKS.', ('It must say {0}. If not, see your PDM admin.' -f $ExpectedYear)) -Who 'PDM admin')
    }
    $match = @($installed | Where-Object { $_.Year -eq $ExpectedYear })
    if ($match.Count -gt 0) {
        $m = $match[0]
        if ($m.Version -and $m.Version.FileMajor -eq $ExpectedMajor) {
            return (New-PdmResult -Id 'C10' -Status 'PASS' -Evidence ('Found ' + $desc + '.'))
        }
        return (New-PdmResult -Id 'C10' -Status 'UNKNOWN' -Evidence ('Found {0}, but its version does not match the expected major version {1}.' -f $desc, $ExpectedMajor) `
                -Why 'PDM Standard works only with SOLIDWORKS of the same year.' `
                -Fix @('Open SOLIDWORKS and check Help > About SOLIDWORKS.', 'Send what it says, with this report, to your PDM admin.') -Who 'PDM admin')
    }
    return (New-PdmResult -Id 'C10' -Status 'FAIL' -Evidence ('Found {0}; the vault needs SOLIDWORKS {1}.' -f $desc, $ExpectedYear) `
            -Why 'PDM Standard works only with SOLIDWORKS of the same year as the PDM client.' -Fix $fixYear -Who 'You')
}

# ---- C11 PDM add-in (asks the user) ----

function Test-PdmC11 {
    param([string]$Answer, $C10)
    if ($C10 -and $C10.Status -eq 'INFO') {
        return (New-PdmResult -Id 'C11' -Status 'INFO' -Evidence 'Not applicable: SOLIDWORKS is not installed.')
    }
    switch ($Answer) {
        '1' { return (New-PdmResult -Id 'C11' -Status 'CONFIRMED' -Evidence 'You said the SOLIDWORKS PDM add-in is ticked in Tools > Add-Ins.') }
        '2' {
            return (New-PdmResult -Id 'C11' -Status 'WARN' -Evidence 'You said the SOLIDWORKS PDM add-in is in the list but not ticked.' `
                    -Why 'Without the add-in, SOLIDWORKS cannot check files in and out of the vault.' `
                    -Fix @('Open SOLIDWORKS.', 'Choose Tools > Add-Ins.', 'Tick SOLIDWORKS PDM in both columns (Active Add-ins and Start Up).', 'Click OK.') -Who 'You' `
                    -Retest 'Restart SOLIDWORKS and check that the SOLIDWORKS PDM tab or menu appears.')
        }
        '3' {
            return (New-PdmResult -Id 'C11' -Status 'WARN' -Evidence 'You said SOLIDWORKS PDM is not in the Tools > Add-Ins list.' `
                    -Why 'Without the add-in, SOLIDWORKS cannot check files in and out of the vault.' `
                    -Fix @('Send this report to your PDM admin.', 'The PDM client may need to be reinstalled with its SOLIDWORKS add-in.') -Who 'PDM admin')
        }
        default {
            return (New-PdmResult -Id 'C11' -Status 'WARN' -Evidence 'Not checked: you could not look at Tools > Add-Ins now.' `
                    -Why 'Without the add-in, SOLIDWORKS cannot check files in and out of the vault.' `
                    -Fix @('Open SOLIDWORKS.', 'Choose Tools > Add-Ins and make sure SOLIDWORKS PDM is ticked in both columns.') -Who 'You' `
                    -Retest 'Run the checker again and answer this question.')
        }
    }
}

function Read-PdmC11Answer {
    Write-PdmLine ''
    Write-PdmLine 'Question about SOLIDWORKS (C11):'
    Write-PdmLine '  Open SOLIDWORKS, choose Tools > Add-Ins, and look for "SOLIDWORKS PDM".'
    return (Read-PdmChoice -Question 'What do you see?' -Options @(
            @{ Key = '1'; Text = 'SOLIDWORKS PDM is ticked' },
            @{ Key = '2'; Text = 'It is in the list but not ticked' },
            @{ Key = '3'; Text = 'It is not in the list' },
            @{ Key = '4'; Text = 'I cannot check now' }))
}

# ---- C12 Free disk space ----

function Get-PdmDiskFacts {
    param([string]$ViewPath)
    $root = [System.IO.Path]::GetPathRoot($ViewPath)
    $d = New-Object System.IO.DriveInfo $root
    $ready = $d.IsReady
    return [pscustomobject]@{
        Root      = $root
        IsReady   = $ready
        FreeBytes = $(if ($ready) { $d.AvailableFreeSpace } else { $null })
    }
}

function Test-PdmC12 {
    param($Facts)
    if (-not $Facts.IsReady -or $null -eq $Facts.FreeBytes) {
        return (New-PdmResult -Id 'C12' -Status 'UNKNOWN' -Evidence ('Could not read free space on drive {0}.' -f $Facts.Root) `
                -Why 'Files you get from the vault are stored on this drive.' `
                -Fix @('Open File Explorer > This PC and check the free space on that drive.') -Who 'You')
    }
    $gb = [math]::Round($Facts.FreeBytes / 1GB, 1)
    $ev = ('{0} GB free on drive {1}.' -f $gb, $Facts.Root)
    if ($Facts.FreeBytes -ge $script:PdmMinFreeBytes) {
        return (New-PdmResult -Id 'C12' -Status 'PASS' -Evidence $ev)
    }
    return (New-PdmResult -Id 'C12' -Status 'WARN' -Evidence ($ev + ' Less than 5 GB.') `
            -Why 'Getting files from the vault can fail when the drive is nearly full.' `
            -Fix @('Free up space: empty the Recycle Bin and remove files you no longer need.', 'Settings > System > Storage shows what uses the most space.') -Who 'You')
}

# ---- Stage runner ----

function Invoke-PdmStage1 {
    param($Config, $Session)
    Write-PdmLine ''
    Write-PdmLine $script:PdmStageNames[1] 'Cyan'

    [void](Add-PdmResult $Session (Invoke-PdmCheck 'C1' { Test-PdmC1 (Get-PdmOsFacts) }))

    $script:pdmCpu = $null
    $c2 = Add-PdmResult $Session (Invoke-PdmCheck 'C2' { $script:pdmCpu = Get-PdmCpuFacts; Test-PdmC2 $script:pdmCpu })
    $arch = $null
    if ($script:pdmCpu) { $arch = Get-PdmArchName $script:pdmCpu.Architecture }
    $Session.Context['Arch'] = $arch
    $Session.Architecture = $(if ($arch) { $arch } else { 'unknown' })

    [void](Add-PdmResult $Session (Invoke-PdmCheck 'C3' { Test-PdmC3 (Get-PdmComputerFacts) }))

    $script:pdmC4 = $null
    $c4 = Add-PdmResult $Session (Invoke-PdmCheck 'C4' { $script:pdmC4 = Get-PdmClientFileFacts $Config.pdmInstallDir; Test-PdmC4 $script:pdmC4 })
    $dll = Join-Path $Config.pdmInstallDir 'EdmInterface.dll'
    if ($c4.Status -eq 'FAIL' -and $script:pdmC4 -and -not $script:pdmC4.Files['EdmInterface.dll']) {
        [void](Add-PdmResult $Session (New-PdmSkip 'C5' 'C4 failed: EdmInterface.dll is missing'))
    }
    else {
        [void](Add-PdmResult $Session (Invoke-PdmCheck 'C5' { Test-PdmC5 (Get-PdmFileVersion $dll) $Config.pdmMajorVersion $dll }))
    }

    [void](Add-PdmResult $Session (Invoke-PdmCheck 'C6' { Test-PdmC6 (Get-PdmNetFacts) }))
    [void](Add-PdmResult $Session (Invoke-PdmCheck 'C7' { Test-PdmC7 (Get-PdmOdbcFacts) }))
    [void](Add-PdmResult $Session (Invoke-PdmCheck 'C8' { Test-PdmC8 (Get-PdmWebView2Facts) }))
    [void](Add-PdmResult $Session (Invoke-PdmCheck 'C9' { Test-PdmC9 (Get-PdmVcFacts) }))
    $c10 = Add-PdmResult $Session (Invoke-PdmCheck 'C10' { Test-PdmC10 (Get-PdmSolidworksFacts) $Config.solidworksYear $Config.pdmMajorVersion })
    [void](Add-PdmResult $Session (Invoke-PdmCheck 'C11' {
                $answer = $null
                if ($c10.Status -ne 'INFO') { $answer = Read-PdmC11Answer }
                Test-PdmC11 $answer $c10
            }))
    [void](Add-PdmResult $Session (Invoke-PdmCheck 'C12' { Test-PdmC12 (Get-PdmDiskFacts $Config.defaultViewPath) }))
}
