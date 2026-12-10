# Stage 3: authentication readiness. See spec section 7.
# Reads registry and folders only. The runas password prompt belongs to
# runas.exe in this console window: the checker never reads or redirects it.

$script:PdmHklmRoots = @(
    @{ Label = 'HKLM (64-bit)'; Path = 'HKLM:\SOFTWARE\SolidWorks\Applications\PDMWorks Enterprise\Databases' },
    @{ Label = 'HKLM (32-bit, WOW6432Node)'; Path = 'HKLM:\SOFTWARE\WOW6432Node\SolidWorks\Applications\PDMWorks Enterprise\Databases' })
$script:PdmHkcuVaults = 'HKCU:\Software\SolidWorks\Applications\PDMWorks Enterprise\Vaults'
$script:PdmViewValueNames = @('ServerLoc', 'ServerPort', 'DbServer', 'DbName', 'ShellRoot')

# Returns the first FAIL in N2..N6 as "N3 failed", or $null.
function Get-PdmNetworkStop {
    param([object[]]$Results)
    foreach ($id in 'N2', 'N3', 'N4', 'N5', 'N6') {
        $r = @($Results | Where-Object { $_.Id -eq $id })
        if ($r.Count -gt 0 -and $r[-1].Status -eq 'FAIL') { return ('{0} ({1}) failed' -f $id, $r[-1].Name) }
    }
    return $null
}

# ---- A1 / A2 registry ----

function Get-PdmVaultRegFacts {
    param([string]$Vault)
    $views = @()
    foreach ($root in $script:PdmHklmRoots) {
        $p = Join-Path $root.Path $Vault
        $exists = Test-PdmRegKey $p
        $values = @{}
        if ($exists) {
            foreach ($n in $script:PdmViewValueNames) { $values[$n] = Get-PdmRegValue $p $n }
        }
        $views += [pscustomobject]@{ Label = $root.Label; Path = $p; Exists = $exists; Values = $values }
    }
    return [pscustomobject]@{
        Vault      = $Vault
        Views      = $views
        HkcuExists = (Test-PdmRegKey (Join-Path $script:PdmHkcuVaults $Vault))
    }
}

function Get-PdmAttachFix {
    param($Config)
    return @('Choose "Yes" when the checker offers the guided attach, or run the checker again and choose the full check.',
        ('In View Setup, add the server by its IP address {0} and port {1}, then select the vault {2}.' -f $Config.serverIp, $Config.archivePort, $Config.vaultName))
}

function Test-PdmA1 {
    param($Facts, $Config)
    $found = @($Facts.Views | Where-Object { $_.Exists })
    $hkcu = if ($Facts.HkcuExists) { 'Your user settings for the vault (HKCU) exist.' } else { 'No user settings for the vault (HKCU) yet; normal before the first login.' }
    if ($found.Count -gt 0) {
        return (New-PdmResult -Id 'A1' -Status 'PASS' -Evidence (('Vault view "{0}" is registered in {1}. ' -f $Facts.Vault, (($found | ForEach-Object { $_.Label }) -join ' and ')) + $hkcu))
    }
    return (New-PdmResult -Id 'A1' -Status 'FAIL' -Evidence (('No vault view "{0}" is registered on this computer. ' -f $Facts.Vault) + $hkcu) `
            -Why 'You need a local vault view before you can log in to the vault.' -Fix (Get-PdmAttachFix $Config) -Who 'You' `
            -Retest 'After View Setup finishes, press Enter in the checker to re-check, or run the checker again.')
}

function Test-PdmIsIp { param([string]$Text) return ($Text -match '^\d+\.\d+\.\d+\.\d+$') }

# $Resolver turns a name into addresses; injected so tests need no network.
function Test-PdmA2 {
    param($Facts, $Config, [scriptblock]$Resolver)
    $found = @($Facts.Views | Where-Object { $_.Exists })
    if ($found.Count -eq 0) { return (New-PdmSkip 'A2' 'A1 failed (no vault view)') }
    $rank = @{ PASS = 0; WARN = 1; UNKNOWN = 2; FAIL = 3 }
    $worst = 'PASS'
    $notes = @()
    foreach ($v in $found) {
        $vals = $v.Values
        $bad = @()
        $missing = @($script:PdmViewValueNames | Where-Object { $_ -ne 'ShellRoot' -and ($null -eq $vals[$_] -or [string]$vals[$_] -eq '') })
        if ($missing.Count -gt 0) {
            $notes += ('{0}: value(s) missing: {1}' -f $v.Label, ($missing -join ', '))
            if ($rank['UNKNOWN'] -gt $rank[$worst]) { $worst = 'UNKNOWN' }
        }
        $loc = [string]$vals['ServerLoc']
        if ($loc -and $loc -ne $Config.serverIp) {
            if (-not (Test-PdmIsIp $loc) -and $Resolver -and (@(& $Resolver $loc) -contains $Config.serverIp)) {
                $notes += ('{0}: ServerLoc is the name "{1}", which leads to {2}. Works, but the guide uses the IP address.' -f $v.Label, $loc, $Config.serverIp)
                if ($rank['WARN'] -gt $rank[$worst]) { $worst = 'WARN' }
            }
            else { $bad += ('ServerLoc is "{0}", expected "{1}"' -f $loc, $Config.serverIp) }
        }
        $port = [string]$vals['ServerPort']
        if ($port -and $port -ne [string]$Config.archivePort) { $bad += ('ServerPort is {0}, expected {1}' -f $port, $Config.archivePort) }
        $db = [string]$vals['DbServer']
        if ($db -and $db -ine $Config.dbServer) { $bad += ('DbServer is "{0}", expected "{1}"' -f $db, $Config.dbServer) }
        $dbn = [string]$vals['DbName']
        if ($dbn -and $dbn -ine $Config.vaultName) { $bad += ('DbName is "{0}", expected "{1}"' -f $dbn, $Config.vaultName) }
        if ($bad.Count -gt 0) {
            $notes += ('{0}: {1}' -f $v.Label, ($bad -join '; '))
            $worst = 'FAIL'
        }
    }
    $okText = ('Vault view settings match: server {0}, port {1}, database {2}.' -f $Config.serverIp, $Config.archivePort, $Config.dbServer)
    if ($worst -eq 'PASS') { return (New-PdmResult -Id 'A2' -Status 'PASS' -Evidence $okText) }
    $ev = ($notes -join ' | ')
    $why = 'The vault view must point at the current server, or login and file transfers fail.'
    switch ($worst) {
        'WARN' {
            return (New-PdmResult -Id 'A2' -Status 'WARN' -Evidence $ev -Why $why `
                    -Fix @('Nothing to do now. If the server name stops working, ask your PDM admin to help re-create the view using the IP address.') -Who 'You')
        }
        'UNKNOWN' {
            return (New-PdmResult -Id 'A2' -Status 'UNKNOWN' -Evidence $ev -Why $why `
                    -Fix @('Send this report to your PDM admin. The vault view may be incomplete and need to be re-created.') -Who 'PDM admin')
        }
        default {
            return (New-PdmResult -Id 'A2' -Status 'FAIL' -Evidence $ev -Why $why `
                    -Fix @('The vault view points at an old or wrong server (often because the server IP address changed).',
                    'Send this report to your PDM admin, who will help you remove the old view and create a new one with the guided attach.') `
                    -Who 'PDM admin')
        }
    }
}

# ---- A3 view folder ----

function Test-PdmA3 {
    param([string]$DefaultPath, [string]$UserPath, [bool]$DefaultExists, [bool]$UserExists, [string]$RegistryRoot)
    if ($DefaultExists) {
        return (New-PdmResult -Id 'A3' -Status 'PASS' -Evidence ('The vault view folder {0} exists.' -f $DefaultPath))
    }
    if ($UserPath -and $UserExists) {
        return (New-PdmResult -Id 'A3' -Status 'PASS' -Evidence ('{0} does not exist, but you gave {1}, which exists.' -f $DefaultPath, $UserPath))
    }
    $ev = ('The vault view folder {0} does not exist.' -f $DefaultPath)
    if ($UserPath) { $ev += (' The folder you gave, {0}, does not exist either.' -f $UserPath) }
    if ($RegistryRoot) { $ev += (' PDM settings name the view folder {0}.' -f $RegistryRoot) }
    return (New-PdmResult -Id 'A3' -Status 'FAIL' -Evidence $ev `
            -Why 'PDM keeps your copies of vault files in this folder. Without it you cannot open the vault.' `
            -Fix @('Run the guided attach again (View Setup) and choose C:\ as the location.', 'If the folder was deleted, your PDM admin can help remove the old view first.') `
            -Who 'You')
}

# ---- A4 saved credentials (information only) ----

function Get-PdmCmdkeyLines {
    param([string]$Text, [string[]]$Needles)
    $out = @()
    if (-not $Text) { return $out }
    foreach ($line in ($Text -split "`r?`n")) {
        $t = $line.Trim()
        if (-not $t) { continue }
        foreach ($n in $Needles) {
            if ($n -and $t.IndexOf($n, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $out += $t; break }
        }
    }
    return $out
}

function Test-PdmA4 {
    param($ProcessResult, $Config)
    if ($null -eq $ProcessResult -or $ProcessResult.TimedOut -or $ProcessResult.ExitCode -ne 0) {
        return (New-PdmResult -Id 'A4' -Status 'INFO' -Evidence 'Could not list saved Windows credentials (cmdkey did not answer).')
    }
    $lines = @(Get-PdmCmdkeyLines $ProcessResult.StdOut @($Config.serverIp, $Config.serverName))
    if ($lines.Count -eq 0) {
        return (New-PdmResult -Id 'A4' -Status 'INFO' -Evidence 'No saved Windows credentials for the server.')
    }
    return (New-PdmResult -Id 'A4' -Status 'INFO' -Evidence ('Saved Windows credentials mention the server: {0}. An old saved password here can make adding the server fail; it can be removed in Control Panel > Credential Manager > Windows Credentials.' -f ($lines -join ' / ')))
}

# ---- Guided attach ----

function Get-PdmRunasArguments {
    param($Config)
    $exe = Join-Path $Config.pdmInstallDir 'ViewSetup.exe'
    # runas takes the program as one argument; the inner \" keep the path
    # with spaces together when runas starts it.
    return ('/netonly /user:{0} "\"{1}\""' -f $Config.attachUser, $exe)
}

function Show-PdmAttachGuide {
    param($Config)
    $exe = Join-Path $Config.pdmInstallDir 'ViewSetup.exe'
    Write-PdmLine ''
    Write-PdmLine 'GUIDED ATTACH: create your local vault view' 'Cyan'
    Write-PdmLine ''
    Write-PdmLine 'Step 1 of 4: start View Setup with the server''s Windows account.'
    Write-PdmLine ('  The checker can run:  runas /netonly /user:{0} "{1}"' -f $Config.attachUser, $exe)
    Write-PdmLine ('  runas will ask: "Enter the password for {0}:".' -f $Config.attachUser)
    Write-PdmLine '  Type the password your PDM admin gave you for this account and press Enter.'
    Write-PdmLine '  NOTHING appears on screen while you type. That is normal.'
    Write-PdmLine '  The checker does not see or keep this password; it goes straight to Windows.'
    Write-PdmLine '  A wrong password is only reported later, inside View Setup.'
    Write-PdmLine '  A Windows Hello PIN does not work here.'
    Write-PdmLine '  View Setup may also ask for administrator rights on this computer. If you'
    Write-PdmLine '  do not have them, ask whoever manages your computer to help.'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
        Write-PdmLine ('  ViewSetup.exe was not found at {0}. Install the PDM client first (see C4).' -f $exe) 'Red'
        return
    }
    if (Read-PdmYesNo 'Start View Setup this way now?') {
        try {
            $p = Start-Process -FilePath 'runas.exe' -ArgumentList (Get-PdmRunasArguments $Config) -NoNewWindow -Wait -PassThru
            if ($p.ExitCode -ne 0) {
                Write-PdmLine ('  runas reported error code {0}. View Setup may not have started.' -f $p.ExitCode) 'Yellow'
            }
        }
        catch { Write-PdmLine ('  Could not start runas: ' + $_.Exception.Message) 'Red' }
    }
    Write-PdmLine ''
    Write-PdmLine 'Step 2 of 4: in View Setup, click Next, then "Add server".'
    Write-PdmLine ('  Enter the IP address {0} (not the server name) and port {1}.' -f $Config.serverIp, $Config.archivePort)
    Wait-PdmEnter 'Press Enter when the server is added'
    Write-PdmLine ''
    Write-PdmLine ('Step 3 of 4: tick the vault {0}, choose C:\ as the location, and click Finish.' -f $Config.vaultName)
    Wait-PdmEnter 'Press Enter when View Setup has finished'
    Write-PdmLine ''
    Write-PdmLine 'Step 4 of 4: the checker will now check the view again (A1 to A3).'
}

# ---- A5 guided login ----

$script:PdmLoginOptions = @(
    @{ Key = '1'; Text = 'I logged in and can see the vault folders' },
    @{ Key = '2'; Text = 'Wrong user name or password' },
    @{ Key = '3'; Text = '"Could not log into the database"' },
    @{ Key = '4'; Text = '"could not access the registry"' },
    @{ Key = '5'; Text = '"Could not access the item in the database"' },
    @{ Key = '6'; Text = 'It cannot find the archive server' },
    @{ Key = '7'; Text = 'Something else (you can type the message)' },
    @{ Key = '8'; Text = 'I did not try to log in (skip)' })

function Show-PdmLoginGuide {
    param($Config, [string]$Arch, [string]$ViewPath)
    Write-PdmLine ''
    Write-PdmLine 'LOG IN TO THE VAULT' 'Cyan'
    Write-PdmLine '  Use YOUR PDM user name and password (not the server account used in View Setup).'
    if ($Arch -ne 'ARM64') {
        Write-PdmLine ''
        Write-PdmLine '  On a normal (x64) Windows PC:'
        Write-PdmLine ('  1. Open File Explorer and go to {0}' -f $ViewPath)
        Write-PdmLine '  2. A PDM login window appears. Sign in with your PDM user name and password.'
        Write-PdmLine '  3. On Windows 11, PDM commands are under right-click > "Show more options".'
    }
    if ($Arch -ne 'x64') {
        Write-PdmLine ''
        Write-PdmLine '  On Windows on ARM (Parallels on a Mac):'
        Write-PdmLine '  1. Start PDM File Viewer (FileViewer.exe).'
        Write-PdmLine ('  2. Choose File > Open and browse to {0}' -f $ViewPath)
        Write-PdmLine '  3. A PDM login window appears. Sign in with your PDM user name and password.'
        Write-PdmLine '  File Explorer has no PDM menus on ARM. That is expected, not a fault.'
    }
}

function Start-PdmLoginTool {
    param($Config, [string]$Arch, [string]$ViewPath)
    try {
        if ($Arch -eq 'ARM64') {
            $fv = Join-Path $Config.pdmInstallDir 'FileViewer.exe'
            if (Read-PdmYesNo 'Start PDM File Viewer now?') { Start-Process -FilePath $fv }
        }
        elseif ($Arch -eq 'x64' -and $ViewPath) {
            if (Read-PdmYesNo 'Open the vault folder in File Explorer now?') {
                Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $ViewPath)
            }
        }
    }
    catch { Write-PdmLine ('  Could not start it: ' + $_.Exception.Message) 'Yellow' }
}

# Keeps typed text safe for the report: printable ASCII only, limited length.
function Get-PdmSafeUserText {
    param([string]$Text)
    if (-not $Text) { return '' }
    $clean = -join ($Text.ToCharArray() | ForEach-Object { if ([int]$_ -ge 32 -and [int]$_ -le 126) { $_ } else { '?' } })
    if ($clean.Length -gt 300) { $clean = $clean.Substring(0, 300) + '...' }
    return $clean.Trim()
}

function Test-PdmA5 {
    param([string]$Answer, [string]$OtherText, $Config)
    $retest = 'Run the checker again and choose the full check.'
    switch ($Answer) {
        '1' { return (New-PdmResult -Id 'A5' -Status 'CONFIRMED' -Evidence 'You said you logged in to the vault. Stage 4 (D1) will try to prove it.') }
        '2' {
            return (New-PdmResult -Id 'A5' -Status 'FAIL' -Evidence 'Login failed: wrong user name or password.' `
                    -Why 'You cannot use the vault until your PDM login works.' `
                    -Fix @('Use your PDM user name, not your Windows or Caltech login.', 'Check Caps Lock.', 'If it still fails, ask your PDM admin to check that your PDM user exists and to reset its password.') `
                    -Who 'You' -Retest $retest)
        }
        '3' {
            return (New-PdmResult -Id 'A5' -Status 'FAIL' -Evidence 'Login failed: "Could not log into the database".' `
                    -Why 'The PDM client reached the archive server but not the database, which it finds by server name.' `
                    -Fix @('Look at N5 and N6 in this report; if either failed, follow its steps first.', 'If they passed, send this report to your PDM admin.') `
                    -Who 'PDM admin' -Retest $retest)
        }
        '4' {
            return (New-PdmResult -Id 'A5' -Status 'FAIL' -Evidence 'Error: "could not access the registry".' `
                    -Why 'This happens when View Setup runs without the server''s Windows account.' `
                    -Fix @('Run the checker again and use the guided attach, which starts View Setup with runas /netonly.', 'If it still happens, send this report to your PDM admin.') `
                    -Who 'You' -Retest $retest)
        }
        '5' {
            return (New-PdmResult -Id 'A5' -Status 'FAIL' -Evidence 'Error: "Could not access the item in the database".' `
                    -Why 'Your PDM user may not have permission for the vault or the test folder.' `
                    -Fix @('Send this report to your PDM admin to check your PDM user''s permissions.') `
                    -Who 'PDM admin' -Retest $retest)
        }
        '6' {
            return (New-PdmResult -Id 'A5' -Status 'FAIL' -Evidence 'Error: the archive server cannot be found.' `
                    -Why 'The vault view must reach the archive server at the configured IP address.' `
                    -Fix @('Make sure the VPN is connected inside Windows (see N1 and N2).', 'Check A2 in this report: the view may point at an old IP address.', 'If both are fine, send this report to your PDM admin.') `
                    -Who 'You' -Retest $retest)
        }
        '7' {
            $t = Get-PdmSafeUserText $OtherText
            if (-not $t) { $t = '(no message typed)' }
            return (New-PdmResult -Id 'A5' -Status 'FAIL' -Evidence ('Login did not work. Message you typed: ' + $t) `
                    -Why 'You cannot use the vault until login works.' `
                    -Fix @('Send this report to your PDM admin.', 'A screenshot of the error message also helps.') `
                    -Who 'PDM admin' -Retest $retest)
        }
        default {
            return (New-PdmResult -Id 'A5' -Status 'UNKNOWN' -Evidence 'Login was not tried.' `
                    -Why 'The checker cannot tell whether you can log in to the vault.' `
                    -Fix @('Run the checker again and follow the login steps.') -Who 'You' -Retest $retest)
        }
    }
}

# ---- Stage runner ----

function Get-PdmTestFilePath {
    param($Config, [string]$ViewPath)
    return (Join-Path (Join-Path $ViewPath $Config.testFolder) $Config.testFile)
}

function Invoke-PdmViewChecks {
    param($Config, $Session)
    $facts = Get-PdmFactsSafely { Get-PdmVaultRegFacts $Config.vaultName }
    $a1 = Add-PdmResult $Session (Invoke-PdmCheck 'A1' { Assert-PdmFacts $facts; Test-PdmA1 $facts $Config })
    $resolver = { param($n) @((Resolve-PdmName $n).Addresses) }
    if ($a1.Status -eq 'PASS') {
        [void](Add-PdmResult $Session (Invoke-PdmCheck 'A2' { Test-PdmA2 $facts $Config $resolver }))
    }
    else { [void](Add-PdmResult $Session (New-PdmSkip 'A2' 'A1 did not pass')) }

    $Session.Context['ViewPath'] = $null
    [void](Add-PdmResult $Session (Invoke-PdmCheck 'A3' {
                $default = $Config.defaultViewPath
                $defaultExists = [bool](Test-Path -LiteralPath $default -PathType Container)
                $regRoot = $null
                if ($facts -and $facts.PSObject.Properties['Views']) {
                    $v = @($facts.Views | Where-Object { $_.Exists -and $_.Values['ShellRoot'] })
                    if ($v.Count -gt 0) { $regRoot = ([string]$v[0].Values['ShellRoot']).TrimEnd('\') }
                }
                $userPath = $null; $userExists = $false
                if ($defaultExists) { $Session.Context['ViewPath'] = $default }
                else {
                    Write-PdmLine ''
                    Write-PdmLine ('The vault view folder {0} was not found.' -f $default) 'Yellow'
                    if ($regRoot) { Write-PdmLine ('PDM settings on this computer name the folder: {0}' -f $regRoot) }
                    $userPath = Get-PdmSafeUserText (Read-PdmLine 'Type the full path of your vault view folder, or just press Enter if you have none')
                    $userPath = $userPath.Trim('"').TrimEnd('\')
                    if ($userPath) {
                        $userExists = [bool](Test-Path -LiteralPath $userPath -PathType Container)
                        if ($userExists) { $Session.Context['ViewPath'] = $userPath }
                    }
                }
                Test-PdmA3 $default $userPath $defaultExists $userExists $regRoot
            }))
}

function Invoke-PdmStage3 {
    param($Config, $Session)
    Write-PdmLine ''
    Write-PdmLine $script:PdmStageNames[3] 'Cyan'
    $Session.Context['StopReason'] = $null

    $stop = Get-PdmNetworkStop @($Session.Results)
    if ($stop) {
        $Session.Context['StopReason'] = $stop
        Write-PdmLine ('  Stopping here: {0}, so login cannot succeed yet. Fix that first.' -f $stop) 'Yellow'
        foreach ($id in 'A1', 'A2', 'A3', 'A4', 'A5', 'D1', 'D2', 'D3') {
            [void](Add-PdmResult $Session (New-PdmSkip $id $stop))
        }
        return
    }

    Write-PdmLine ''
    Write-PdmLine '  PDM uses two different logins:'
    Write-PdmLine ('  1. The Windows account on the server ({0}). Used once, when adding' -f $Config.attachUser)
    Write-PdmLine '     the server in View Setup. Your PDM admin gives you its password.'
    Write-PdmLine '     A Windows Hello PIN does not work there.'
    Write-PdmLine '  2. Your own PDM user, for the vault itself. Your PDM admin must create'
    Write-PdmLine '     it before you try.'

    Invoke-PdmViewChecks -Config $Config -Session $Session
    while (@($Session.Results | Where-Object { $_.Id -in 'A1', 'A3' -and $_.Status -eq 'FAIL' }).Count -gt 0) {
        if (-not (Read-PdmYesNo 'Your vault view is missing or incomplete. Start the guided attach (View Setup) now?')) { break }
        Show-PdmAttachGuide -Config $Config
        Write-PdmLine ''
        Invoke-PdmViewChecks -Config $Config -Session $Session
    }

    [void](Add-PdmResult $Session (Invoke-PdmCheck 'A4' {
                Test-PdmA4 (Invoke-PdmProcess -FilePath (Join-Path ([Environment]::GetFolderPath('System')) 'cmdkey.exe') -Arguments '/list' -TimeoutSeconds 15) $Config
            }))

    $viewPath = $Session.Context['ViewPath']
    $blocked = @($Session.Results | Where-Object { $_.Id -in 'A1', 'A3' -and $_.Status -ne 'PASS' })
    if ($blocked.Count -gt 0 -or -not $viewPath) {
        $why = ('{0} did not pass' -f (($blocked | ForEach-Object { $_.Id }) -join ' and '))
        if (-not $blocked.Count) { $why = 'no vault view folder was found' }
        [void](Add-PdmResult $Session (New-PdmSkip 'A5' $why))
        return
    }

    # Record this BEFORE any login instructions (spec section 7, D1).
    $testFile = Get-PdmTestFilePath $Config $viewPath
    $Session.Context['TestFilePath'] = $testFile
    $Session.Context['TestFilePreExisted'] = [bool](Test-Path -LiteralPath $testFile)

    Show-PdmLoginGuide -Config $Config -Arch $Session.Context['Arch'] -ViewPath $viewPath
    Start-PdmLoginTool -Config $Config -Arch $Session.Context['Arch'] -ViewPath $viewPath
    Write-PdmLine ''
    Write-PdmLine '  Do not close this window. Come back here after you try to log in.'
    [void](Add-PdmResult $Session (Invoke-PdmCheck 'A5' {
                $answer = Read-PdmChoice -Question 'What happened when you logged in?' -Options $script:PdmLoginOptions
                $other = $null
                if ($answer -eq '7') {
                    Write-PdmLine '  Type the error message exactly as shown. NEVER type a password here.' 'Yellow'
                    $other = Read-PdmLine 'Error message'
                }
                Test-PdmA5 $answer $other $Config
            }))
}
