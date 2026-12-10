# Stage 2: network readiness. See spec section 6.
# The tool tests by IP; PDM reaches the database by name, so N5 and N6 test the name.
# Ping is never used as evidence: the VPN blocks it.

# Runs a fact collector. A collector error is kept and later turned into
# UNKNOWN by the judge, so one failure never stops the stage.
function Get-PdmFactsSafely {
    param([scriptblock]$Collect)
    try { return (& $Collect) }
    catch { return [pscustomobject]@{ CollectError = $_.Exception.Message } }
}

function Assert-PdmFacts {
    param($Facts)
    if ($null -eq $Facts) { throw 'No facts were collected.' }
    if ($Facts.PSObject.Properties['CollectError']) { throw $Facts.CollectError }
}

function Get-PdmInnerMessage {
    param($ErrorRecord)
    $e = $ErrorRecord.Exception
    while ($e.InnerException) { $e = $e.InnerException }
    return $e.Message
}

# ---- TCP ----

function Test-PdmTcpConnect {
    param([string]$Target, [int]$Port, [int]$TimeoutMs = 5000, [int]$Attempts = 2)
    $errors = @()
    for ($i = 1; $i -le $Attempts; $i++) {
        $client = New-Object System.Net.Sockets.TcpClient
        try {
            $ar = $client.BeginConnect($Target, $Port, $null, $null)
            if ($ar.AsyncWaitHandle.WaitOne($TimeoutMs)) {
                $client.EndConnect($ar)
                if ($client.Connected) {
                    return [pscustomobject]@{ Target = $Target; Port = $Port; Connected = $true; Attempt = $i; Errors = $errors }
                }
                $errors += 'not connected'
            }
            else { $errors += ('no answer within {0} s' -f ($TimeoutMs / 1000)) }
        }
        catch { $errors += (Get-PdmInnerMessage $_) }
        finally { $client.Close() }
    }
    return [pscustomobject]@{ Target = $Target; Port = $Port; Connected = $false; Attempt = $Attempts; Errors = $errors }
}

function Format-PdmTcpEvidence {
    param($Facts)
    if ($Facts.Connected) { return ('Connected to {0} port {1}.' -f $Facts.Target, $Facts.Port) }
    return ('Could not connect to {0} port {1} ({2} attempts: {3}).' -f $Facts.Target, $Facts.Port, $Facts.Attempt, (($Facts.Errors | Select-Object -Unique) -join '; '))
}

# Advice for N2 and N3 (spec section 6, "Likely causes").
function Get-PdmTcpAdvice {
    param([bool]$OtherConnected, [bool]$VpnOn, [string]$VpnName)
    if ($OtherConnected) {
        return @{
            Who = 'PDM admin'
            Fix = @('The server is reachable, but this one service did not answer.',
                'The PDM admin should check that the service is running on the server and that the server firewall allows this port.')
        }
    }
    if (-not $VpnOn) {
        return @{
            Who = 'You'
            Fix = @(('Connect the {0} inside Windows. On a Mac with Parallels, the VPN must run inside the Windows virtual machine; a VPN on macOS alone is not enough.' -f $VpnName),
                'Run the checker again.',
                'If it still fails with the VPN connected, send the report to your PDM admin.')
        }
    }
    return @{
        Who = 'PDM admin'
        Fix = @('Your VPN is connected, but the server did not answer.',
            'The server may be asleep or switched off, or its IP address may have changed.',
            'Send this report to your PDM admin.')
    }
}

function Test-PdmTcpCheck {
    param([string]$Id, $Facts, [bool]$OtherConnected, [bool]$VpnOn, [string]$VpnName, [string]$Service)
    Assert-PdmFacts $Facts
    $ev = Format-PdmTcpEvidence $Facts
    if ($Facts.Connected) { return (New-PdmResult -Id $Id -Status 'PASS' -Evidence $ev) }
    $a = Get-PdmTcpAdvice -OtherConnected $OtherConnected -VpnOn $VpnOn -VpnName $VpnName
    return (New-PdmResult -Id $Id -Status 'FAIL' -Evidence $ev `
            -Why ('PDM cannot work without reaching the {0}.' -f $Service) -Fix $a.Fix -Who $a.Who)
}

# ---- N4 SQL Browser (UDP) ----

function New-PdmSqlBrowserRequest {
    param([string]$Instance)
    $bytes = New-Object System.Collections.Generic.List[byte]
    $bytes.Add(4)
    $bytes.AddRange([System.Text.Encoding]::ASCII.GetBytes($Instance))
    $bytes.Add(0)
    return , $bytes.ToArray()
}

function Invoke-PdmSqlBrowserQuery {
    param([string]$Ip, [int]$Port, [string]$Instance, [int]$TimeoutMs = 3000, [int]$Attempts = 3)
    $req = New-PdmSqlBrowserRequest $Instance
    $errors = @()
    for ($i = 1; $i -le $Attempts; $i++) {
        $udp = New-Object System.Net.Sockets.UdpClient
        try {
            $udp.Client.ReceiveTimeout = $TimeoutMs
            $udp.Connect($Ip, $Port)
            [void]$udp.Send($req, $req.Length)
            $ep = New-Object System.Net.IPEndPoint ([System.Net.IPAddress]::Any, 0)
            $reply = $udp.Receive([ref]$ep)
            return [pscustomobject]@{ Replied = $true; Bytes = $reply; Attempt = $i; Errors = $errors }
        }
        catch { $errors += (Get-PdmInnerMessage $_) }
        finally { $udp.Close() }
    }
    return [pscustomobject]@{ Replied = $false; Bytes = $null; Attempt = $Attempts; Errors = $errors }
}

# Parses an SVR_RESP reply: byte 0x05, 2-byte little-endian length, then
# "ServerName;X;InstanceName;Y;...;tcp;1433;;". Returns Problem when the
# reply cannot be trusted.
function ConvertFrom-PdmSqlBrowserReply {
    param([byte[]]$Bytes)
    $r = [pscustomobject]@{ Problem = $null; Fields = @{}; Text = '' }
    if ($null -eq $Bytes -or $Bytes.Length -eq 0) { $r.Problem = 'empty reply'; return $r }
    if ($Bytes.Length -lt 3) { $r.Problem = 'truncated reply (shorter than its 3-byte header)'; return $r }
    if ($Bytes[0] -ne 5) { $r.Problem = ('garbled reply (first byte {0}, expected 5)' -f $Bytes[0]); return $r }
    $declared = [int]$Bytes[1] + 256 * [int]$Bytes[2]
    $available = $Bytes.Length - 3
    if ($declared -eq 0) { $r.Problem = 'empty reply (length 0)'; return $r }
    if ($available -lt $declared) { $r.Problem = ('truncated reply ({0} of {1} bytes)' -f $available, $declared); return $r }
    foreach ($i in 3..($declared + 2)) {
        if ($Bytes[$i] -lt 32 -or $Bytes[$i] -gt 126) { $r.Problem = 'garbled reply (non-text bytes)'; return $r }
    }
    $text = [System.Text.Encoding]::ASCII.GetString($Bytes, 3, $declared)
    $r.Text = $text
    if ($text -notmatch '^ServerName;') { $r.Problem = 'garbled reply (does not start with ServerName)'; return $r }
    # First instance record ends at ";;".
    $record = $text
    $end = $text.IndexOf(';;')
    if ($end -ge 0) { $record = $text.Substring(0, $end) }
    $tokens = $record.Split(';')
    if ($tokens.Count % 2 -ne 0) { $r.Problem = 'garbled reply (unpaired fields)'; return $r }
    $fields = @{}
    for ($i = 0; $i -lt $tokens.Count; $i += 2) {
        $key = $tokens[$i].ToLowerInvariant()
        if (-not $fields.ContainsKey($key)) { $fields[$key] = $tokens[$i + 1] }
    }
    $r.Fields = $fields
    return $r
}

function Test-PdmN4 {
    param($Facts, [string]$Instance, [int]$ExpectedPort, [bool]$TcpSqlConnected)
    Assert-PdmFacts $Facts
    $unknownFix = @('Run the checker again.', 'If this stays UNKNOWN, send the report to your PDM admin.')
    $why = 'PDM finds the SQL Server port through the SQL Browser service.'
    if (-not $Facts.Replied) {
        $ev = ('No reply from SQL Browser (UDP) after {0} attempts: {1}.' -f $Facts.Attempt, (($Facts.Errors | Select-Object -Unique) -join '; '))
        $fix = if ($TcpSqlConnected) {
            @('SQL Server answers, but SQL Browser does not.', 'The PDM admin should check that the SQL Server Browser service is running and that the server firewall allows UDP port 1434 from your address.')
        }
        else { @('SQL Server did not answer either (see N3). Fix that first.', 'Then the PDM admin should check the SQL Server Browser service and UDP port 1434.') }
        return (New-PdmResult -Id 'N4' -Status 'FAIL' -Evidence $ev -Why $why -Fix $fix -Who 'PDM admin')
    }
    $p = ConvertFrom-PdmSqlBrowserReply $Facts.Bytes
    if ($p.Problem) {
        return (New-PdmResult -Id 'N4' -Status 'UNKNOWN' -Evidence ('SQL Browser sent a reply the checker cannot trust: {0}.' -f $p.Problem) -Why $why -Fix $unknownFix -Who 'PDM admin')
    }
    $inst = $p.Fields['instancename']
    if (-not $inst -or $inst -ine $Instance) {
        return (New-PdmResult -Id 'N4' -Status 'UNKNOWN' -Evidence ('SQL Browser answered for instance "{0}", not "{1}".' -f $inst, $Instance) -Why $why -Fix $unknownFix -Who 'PDM admin')
    }
    $tcp = $p.Fields['tcp']
    if (-not $tcp) {
        return (New-PdmResult -Id 'N4' -Status 'UNKNOWN' -Evidence ('SQL Browser answered for "{0}" but listed no TCP port.' -f $inst) -Why $why `
                -Fix @('The PDM admin should check that TCP/IP is enabled for this SQL Server instance.') -Who 'PDM admin')
    }
    $ev = ('SQL Browser reports instance "{0}" on TCP port {1}.' -f $inst, $tcp)
    if ($tcp -eq [string]$ExpectedPort) { return (New-PdmResult -Id 'N4' -Status 'PASS' -Evidence $ev) }
    return (New-PdmResult -Id 'N4' -Status 'FAIL' -Evidence ($ev + (' Expected {0}.' -f $ExpectedPort)) -Why $why `
            -Fix @(('The PDM admin should set the SQL Server instance to a fixed TCP port {0}, or update the checker settings.' -f $ExpectedPort)) -Who 'PDM admin')
}

# ---- N5 name resolution ----

function Resolve-PdmName {
    param([string]$Name, [int]$TimeoutMs = 5000)
    try {
        $ar = [System.Net.Dns]::BeginGetHostAddresses($Name, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne($TimeoutMs)) {
            return [pscustomobject]@{ Name = $Name; Addresses = @(); Error = ('no answer within {0} s' -f ($TimeoutMs / 1000)) }
        }
        $addr = [System.Net.Dns]::EndGetHostAddresses($ar)
        return [pscustomobject]@{ Name = $Name; Addresses = @($addr | ForEach-Object { $_.ToString() }); Error = $null }
    }
    catch {
        return [pscustomobject]@{ Name = $Name; Addresses = @(); Error = (Get-PdmInnerMessage $_) }
    }
}

# Finds hosts-file lines that name the server (exactly, or as name.domain).
function Get-PdmHostsEntries {
    param([string]$Text, [string]$Name)
    $found = @()
    if (-not $Text) { return $found }
    foreach ($line in ($Text -split "`r?`n")) {
        $clean = $line
        $hash = $clean.IndexOf('#')
        if ($hash -ge 0) { $clean = $clean.Substring(0, $hash) }
        $tokens = @($clean.Trim() -split '\s+' | Where-Object { $_ })
        if ($tokens.Count -lt 2) { continue }
        foreach ($t in $tokens[1..($tokens.Count - 1)]) {
            if ($t -ieq $Name -or $t.ToLowerInvariant().StartsWith($Name.ToLowerInvariant() + '.')) {
                $found += [pscustomobject]@{ Ip = $tokens[0]; Line = $clean.Trim() }
                break
            }
        }
    }
    return $found
}

function Get-PdmHostsPath {
    return (Join-Path ([Environment]::GetFolderPath('System')) 'drivers\etc\hosts')
}

function Get-PdmN5Facts {
    param([string]$Name, [int]$Attempts = 3)
    # Up to 3 tries: a name that only resolves on a retry is unreliable
    # (seen on a real client where the name came from LLMNR/NetBIOS).
    $failed = @()
    for ($i = 1; $i -le $Attempts; $i++) {
        $res = Resolve-PdmName $Name
        if (@($res.Addresses).Count -gt 0) { break }
        $failed += $(if ($res.Error) { [string]$res.Error } else { 'no addresses' })
    }
    $hostsText = $null; $hostsError = $null
    try { $hostsText = [System.IO.File]::ReadAllText((Get-PdmHostsPath)) }
    catch { $hostsError = $_.Exception.Message }
    return [pscustomobject]@{
        Name       = $Name
        Addresses  = $res.Addresses
        Error      = $res.Error
        FailedTries = @($failed)
        Hosts      = @(Get-PdmHostsEntries $hostsText $Name)
        HostsError = $hostsError
    }
}

function Test-PdmN5 {
    param($Facts, [string]$ExpectedIp)
    Assert-PdmFacts $Facts
    $name = $Facts.Name
    $hostsNote = ''
    if ($Facts.Hosts.Count -gt 0) {
        $hostsNote = ' Hosts file entries for this name: ' + ((@($Facts.Hosts) | ForEach-Object { '"' + $_.Line + '"' }) -join ', ') + '.'
    }
    elseif ($Facts.HostsError) { $hostsNote = ' Could not read the hosts file: ' + $Facts.HostsError }
    else { $hostsNote = ' No hosts file entry for this name.' }

    $addrs = @($Facts.Addresses)
    $failedTries = @()
    if ($Facts.PSObject.Properties['FailedTries']) { $failedTries = @($Facts.FailedTries) }
    if ($addrs -contains $ExpectedIp -and $failedTries.Count -eq 0) {
        return (New-PdmResult -Id 'N5' -Status 'PASS' -Evidence (('"{0}" resolves to {1}.' -f $name, ($addrs -join ', ')) + $hostsNote))
    }
    $why =('PDM reaches the database by the name "{0}", so the name must lead to {1}. Otherwise vault login fails even though the other network checks pass.' -f $name, $ExpectedIp)
    $hostsFile = 'C:\Windows\System32\drivers\etc\hosts'
    $line = ('{0} {1}' -f $ExpectedIp, $name)
    $old = @($Facts.Hosts | Where-Object { $_.Ip -ne $ExpectedIp })
    $fix = @(
        'This needs administrator rights on your computer. If you do not have them, ask whoever manages your computer to do these steps.',
        'Click Start, type Notepad, right-click Notepad and choose "Run as administrator".',
        ('In Notepad choose File > Open, paste {0} into the File name box, choose "All Files", and open it.' -f $hostsFile))
    if ($old.Count -gt 0) {
        $fix += ('Find the line "{0}" and replace it with: {1}' -f $old[0].Line, $line)
    }
    else { $fix += ('Add this line at the end: {0}' -f $line) }
    $fix += @('Save and close Notepad.', 'Note: this workaround has not yet been tested on this server. If it does not help, send the report to your PDM admin.')

    if ($addrs -contains $ExpectedIp) {
        return (New-PdmResult -Id 'N5' -Status 'WARN' `
                -Evidence (('"{0}" resolved to {1} only after {2} failed {4} ({3}). Name lookup on this computer is unreliable.' -f $name, ($addrs -join ', '), $failedTries.Count, (($failedTries | Select-Object -Unique) -join '; '), $(if ($failedTries.Count -eq 1) { 'try' } else { 'tries' })) + $hostsNote) `
                -Why ($why + ' An unreliable lookup can make login fail now and then.') -Fix $fix -Who 'You')
    }
    $v4 = @($addrs | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' })
    if ($addrs.Count -eq 0) {
        $err = if ($Facts.Error) { ' (' + $Facts.Error + ')' } else { '' }
        return (New-PdmResult -Id 'N5' -Status 'FAIL' -Evidence (('"{0}" could not be resolved{1}.' -f $name, $err) + $hostsNote) -Why $why -Fix $fix -Who 'You')
    }
    if ($v4.Count -gt 0) {
        return (New-PdmResult -Id 'N5' -Status 'FAIL' -Evidence (('"{0}" resolves to {1}, not {2}.' -f $name, ($addrs -join ', '), $ExpectedIp) + $hostsNote) -Why $why -Fix $fix -Who 'You')
    }
    return (New-PdmResult -Id 'N5' -Status 'UNKNOWN' -Evidence (('"{0}" resolves only to IPv6 addresses ({1}), not {2}.' -f $name, ($addrs -join ', '), $ExpectedIp) + $hostsNote) `
            -Why $why -Fix (@('Send the report to your PDM admin first; the steps below may help.') + $fix) -Who 'PDM admin')
}

# ---- N6 SQL by name ----

function Test-PdmN6 {
    param($Facts, $N3)
    Assert-PdmFacts $Facts
    $ev = Format-PdmTcpEvidence $Facts
    if ($Facts.Connected) { return (New-PdmResult -Id 'N6' -Status 'PASS' -Evidence $ev) }
    $why = 'PDM connects to the database by server name, not by IP address.'
    if ($N3 -and $N3.Status -eq 'PASS') {
        return (New-PdmResult -Id 'N6' -Status 'FAIL' -Evidence ($ev + ' The same port works by IP address (N3), so the name leads to the wrong place.') -Why $why `
                -Fix @('Follow the steps for N5 (server name resolution).', 'Run the checker again.') -Who 'You')
    }
    return (New-PdmResult -Id 'N6' -Status 'FAIL' -Evidence ($ev + ' The SQL port also failed by IP address (N3).') -Why $why `
            -Fix @('Fix N3 first (see its steps).', 'Run the checker again.') -Who $(if ($N3 -and $N3.Who) { $N3.Who } else { 'PDM admin' }))
}

# ---- N1 route ----

function Get-PdmRouteFacts {
    param([string]$Ip)
    $out = Invoke-PdmWithTimeout -TimeoutSeconds 20 -ArgumentList @($Ip) -ScriptBlock {
        param($Ip)
        $ErrorActionPreference = 'Stop'
        $route = @(Find-NetRoute -RemoteIPAddress $Ip | Where-Object { $_.InterfaceIndex } | Select-Object -First 1)
        if ($route.Count -eq 0) { return [pscustomobject]@{ Found = $false; Alias = $null; Name = $null; Description = $null } }
        $idx = $route[0].InterfaceIndex
        $ad = @(Get-NetAdapter -InterfaceIndex $idx -IncludeHidden -ErrorAction SilentlyContinue)
        [pscustomobject]@{
            Found       = $true
            Alias       = [string]$route[0].InterfaceAlias
            Name        = $(if ($ad.Count) { [string]$ad[0].Name } else { [string]$route[0].InterfaceAlias })
            Description = $(if ($ad.Count) { [string]$ad[0].InterfaceDescription } else { '' })
        }
    }
    $o = @($out | Where-Object { $null -ne $_ })
    if ($o.Count -eq 0) { throw 'Find-NetRoute returned nothing.' }
    return $o[0]
}

function Test-PdmRouteIsVpn {
    param($Facts, [string]$Pattern)
    if ($null -eq $Facts -or $Facts.PSObject.Properties['CollectError'] -or -not $Facts.Found) { return $false }
    return (($Facts.Name -match $Pattern) -or ($Facts.Description -match $Pattern) -or ($Facts.Alias -match $Pattern))
}

function Test-PdmN1 {
    param($Facts, [string]$Pattern, [string]$VpnName, $N2, $N3)
    $bothPass = ($N2 -and $N2.Status -eq 'PASS' -and $N3 -and $N3.Status -eq 'PASS')
    $vpnFix = @(('Connect the {0} inside Windows. On a Mac with Parallels, the VPN must run inside the Windows virtual machine; a VPN on macOS alone is not enough.' -f $VpnName),
        'Run the checker again.')
    $why = 'Off campus, the PDM server can only be reached through the VPN.'
    if ($null -eq $Facts -or $Facts.PSObject.Properties['CollectError'] -or -not $Facts.Found) {
        $ev = 'Windows could not say which network adapter leads to the server'
        if ($Facts -and $Facts.PSObject.Properties['CollectError']) { $ev += ': ' + $Facts.CollectError }
        if ($bothPass) {
            return (New-PdmResult -Id 'N1' -Status 'UNKNOWN' -Evidence ($ev + '. The server still answered (N2, N3).') -Why $why `
                    -Fix @('Nothing to do if PDM works. Otherwise send the report to your PDM admin.') -Who 'PDM admin')
        }
        return (New-PdmResult -Id 'N1' -Status 'FAIL' -Evidence ($ev + '.') -Why $why -Fix $vpnFix -Who 'You')
    }
    $ev = ('Traffic to the server goes through adapter "{0}" ({1}).' -f $Facts.Name, $Facts.Description)
    if (Test-PdmRouteIsVpn $Facts $Pattern) { return (New-PdmResult -Id 'N1' -Status 'PASS' -Evidence ($ev + ' This is the VPN.')) }
    if ($bothPass) {
        return (New-PdmResult -Id 'N1' -Status 'WARN' -Evidence ($ev + ' This is not the VPN, but the server answered anyway (for example on the campus network).') -Why $why `
                -Fix @(('When you are off campus, connect the {0} inside Windows before using PDM.' -f $VpnName)) -Who 'You')
    }
    return (New-PdmResult -Id 'N1' -Status 'FAIL' -Evidence ($ev + ' This is not the VPN, and the server did not answer.') -Why $why -Fix $vpnFix -Who 'You')
}

# ---- Stage runner ----

function Invoke-PdmStage2 {
    param($Config, $Session)
    Write-PdmLine ''
    Write-PdmLine $script:PdmStageNames[2] 'Cyan'
    Write-PdmLine '  Testing the connection to the server. This can take up to a minute.'

    $ip = $Config.serverIp
    $route = Get-PdmFactsSafely { Get-PdmRouteFacts $ip }
    $vpnOn = Test-PdmRouteIsVpn $route $Config.vpnAdapterPattern
    $arch = Get-PdmFactsSafely { Test-PdmTcpConnect $ip $Config.archivePort }
    $sql = Get-PdmFactsSafely { Test-PdmTcpConnect $ip $Config.sqlPort }
    $archOk = [bool]($arch.PSObject.Properties['Connected'] -and $arch.Connected)
    $sqlOk = [bool]($sql.PSObject.Properties['Connected'] -and $sql.Connected)

    $n2 = Invoke-PdmCheck 'N2' { Test-PdmTcpCheck 'N2' $arch $sqlOk $vpnOn $Config.vpnName 'PDM Archive Server' }
    $n3 = Invoke-PdmCheck 'N3' { Test-PdmTcpCheck 'N3' $sql $archOk $vpnOn $Config.vpnName 'SQL Server database' }
    [void](Add-PdmResult $Session (Invoke-PdmCheck 'N1' { Test-PdmN1 $route $Config.vpnAdapterPattern $Config.vpnName $n2 $n3 }))
    [void](Add-PdmResult $Session $n2)
    [void](Add-PdmResult $Session $n3)

    [void](Add-PdmResult $Session (Invoke-PdmCheck 'N4' {
                $q = Get-PdmFactsSafely { Invoke-PdmSqlBrowserQuery $ip $Config.sqlBrowserPort $Config.sqlInstance }
                Test-PdmN4 $q $Config.sqlInstance $Config.sqlPort $sqlOk
            }))
    [void](Add-PdmResult $Session (Invoke-PdmCheck 'N5' { Test-PdmN5 (Get-PdmFactsSafely { Get-PdmN5Facts $Config.serverName }) $ip }))
    [void](Add-PdmResult $Session (Invoke-PdmCheck 'N6' { Test-PdmN6 (Get-PdmFactsSafely { Test-PdmTcpConnect $Config.serverName $Config.sqlPort }) $n3 }))
}
