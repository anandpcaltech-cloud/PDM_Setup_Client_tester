# Stage 2 rules with fake facts, and real socket code against loopback.
. (Join-Path $PSScriptRoot 'TestKit.ps1')
foreach ($f in (Get-PdmLibFiles)) { . $f }
function Write-PdmLine { param([string]$Text = '', [string]$Color = '') }

function New-Reply {
    param([string]$Text, [int]$DeclaredDelta = 0, [int]$Header = 5)
    $body = [System.Text.Encoding]::ASCII.GetBytes($Text)
    $len = $body.Length + $DeclaredDelta
    return , ([byte[]](@([byte]$Header, [byte]($len % 256), [byte][math]::Floor($len / 256)) + $body))
}
$goodText = 'ServerName;TESTSRV;InstanceName;TESTINST;IsClustered;No;Version;15.0.2000.5;tcp;1433;;'
function Replied { param([byte[]]$b) [pscustomobject]@{ Replied = $true; Bytes = $b; Attempt = 1; Errors = @() } }
function NoReply { [pscustomobject]@{ Replied = $false; Bytes = $null; Attempt = 3; Errors = @('timed out') } }

# ---- N4 parsing and rules ----

Test-Case 'SQL Browser request bytes' {
    $b = New-PdmSqlBrowserRequest 'TESTINST'
    Assert-Equal 10 $b.Length
    Assert-Equal 4 $b[0]; Assert-Equal 0 $b[9]
    Assert-Equal 'TESTINST' ([System.Text.Encoding]::ASCII.GetString($b, 1, 8))
}

Test-Case 'parse good reply' {
    $p = ConvertFrom-PdmSqlBrowserReply (New-Reply $goodText)
    Assert-True ($null -eq $p.Problem) $p.Problem
    Assert-Equal 'TESTINST' $p.Fields['instancename']
    Assert-Equal '1433' $p.Fields['tcp']
}

Test-Case 'parse empty, short, truncated, garbled' {
    Assert-Match 'empty' (ConvertFrom-PdmSqlBrowserReply ([byte[]]@())).Problem
    Assert-Match 'empty' (ConvertFrom-PdmSqlBrowserReply $null).Problem
    Assert-Match 'truncated' (ConvertFrom-PdmSqlBrowserReply ([byte[]]@(5, 10))).Problem
    Assert-Match 'truncated' (ConvertFrom-PdmSqlBrowserReply (New-Reply $goodText -DeclaredDelta 5)).Problem
    Assert-Match 'empty' (ConvertFrom-PdmSqlBrowserReply ([byte[]]@(5, 0, 0))).Problem
    Assert-Match 'garbled' (ConvertFrom-PdmSqlBrowserReply (New-Reply $goodText -Header 7)).Problem
    Assert-Match 'garbled' (ConvertFrom-PdmSqlBrowserReply (New-Reply 'hello world')).Problem
    Assert-Match 'garbled' (ConvertFrom-PdmSqlBrowserReply (New-Reply 'ServerName;X;InstanceName')).Problem
    $bin = [byte[]](@(5, 4, 0) + [byte[]](0x53, 0x00, 0xFF, 0x41))
    Assert-Match 'garbled' (ConvertFrom-PdmSqlBrowserReply $bin).Problem
}

Test-Case 'N4: right port PASS, other port FAIL, no reply FAIL' {
    Assert-Status 'PASS' (Test-PdmN4 (Replied (New-Reply $goodText)) 'testinst' 1433 $true)
    $r = Test-PdmN4 (Replied (New-Reply $goodText.Replace('tcp;1433', 'tcp;50123'))) 'TESTINST' 1433 $true
    Assert-Status 'FAIL' $r; Assert-Match '50123' $r.Evidence
    $r = Test-PdmN4 (NoReply) 'TESTINST' 1433 $true
    Assert-Status 'FAIL' $r; Assert-Match 'SQL Server Browser' ($r.Fix -join ' ')
    Assert-Match 'see N3' ((Test-PdmN4 (NoReply) 'TESTINST' 1433 $false).Fix -join ' ')
}

Test-Case 'N4: empty, truncated, garbled, wrong instance, no tcp are UNKNOWN' {
    Assert-Status 'UNKNOWN' (Test-PdmN4 (Replied ([byte[]]@())) 'TESTINST' 1433 $true)
    Assert-Status 'UNKNOWN' (Test-PdmN4 (Replied (New-Reply $goodText -DeclaredDelta 9)) 'TESTINST' 1433 $true)
    Assert-Status 'UNKNOWN' (Test-PdmN4 (Replied (New-Reply 'garbage;;')) 'TESTINST' 1433 $true)
    Assert-Status 'UNKNOWN' (Test-PdmN4 (Replied (New-Reply $goodText.Replace('TESTINST', 'OTHER'))) 'TESTINST' 1433 $true)
    Assert-Status 'UNKNOWN' (Test-PdmN4 (Replied (New-Reply 'ServerName;TESTSRV;InstanceName;TESTINST;np;\\x\pipe;;')) 'TESTINST' 1433 $true)
}

Test-Case 'collector error becomes UNKNOWN through Invoke-PdmCheck' {
    $facts = Get-PdmFactsSafely { throw 'socket blew up' }
    $r = Invoke-PdmCheck 'N4' { Test-PdmN4 $facts 'X' 1433 $true }
    Assert-Status 'UNKNOWN' $r; Assert-Match 'socket blew up' $r.Evidence
}

# ---- N2/N3 rules and advice ----

function Tcp { param([bool]$ok) [pscustomobject]@{ Target = '192.0.2.44'; Port = 3030; Connected = $ok; Attempt = 2; Errors = @('no answer within 5 s') } }

Test-Case 'N2/N3 PASS and FAIL, with the right likely cause' {
    Assert-Status 'PASS' (Test-PdmTcpCheck 'N2' (Tcp $true) $true $true 'VPN' 'x')
    $r = Test-PdmTcpCheck 'N2' (Tcp $false) $false $false 'Test VPN' 'x'
    Assert-Status 'FAIL' $r; Assert-Equal 'You' $r.Who; Assert-Match 'inside Windows' ($r.Fix -join ' ')
    $r = Test-PdmTcpCheck 'N2' (Tcp $false) $false $true 'Test VPN' 'x'
    Assert-Equal 'PDM admin' $r.Who; Assert-Match 'asleep' ($r.Fix -join ' ')
    $r = Test-PdmTcpCheck 'N3' (Tcp $false) $true $false 'Test VPN' 'x'
    Assert-Equal 'PDM admin' $r.Who; Assert-Match 'firewall' ($r.Fix -join ' ')
}

# ---- N1 rules ----

function Route { param($name, $desc) [pscustomobject]@{ Found = $true; Alias = $name; Name = $name; Description = $desc } }
$pass = New-PdmResult -Id 'N2' -Status 'PASS' -Evidence 'x'
$pass3 = New-PdmResult -Id 'N3' -Status 'PASS' -Evidence 'x'
$fail3 = New-PdmResult -Id 'N3' -Status 'FAIL' -Evidence 'x'

Test-Case 'N1 VPN PASS, not VPN WARN or FAIL, unknown route' {
    $pat = 'AnyConnect|Cisco Secure Client'
    Assert-Status 'PASS' (Test-PdmN1 (Route 'Ethernet 2' 'Cisco AnyConnect Virtual Miniport Adapter') $pat 'VPN' $pass $pass3)
    Assert-Status 'WARN' (Test-PdmN1 (Route 'Ethernet' 'Parallels VirtIO Ethernet Adapter') $pat 'VPN' $pass $pass3)
    Assert-Status 'FAIL' (Test-PdmN1 (Route 'Ethernet' 'Parallels VirtIO Ethernet Adapter') $pat 'VPN' $pass $fail3)
    $none = [pscustomobject]@{ CollectError = 'Find-NetRoute failed' }
    Assert-Status 'UNKNOWN' (Test-PdmN1 $none $pat 'VPN' $pass $pass3)
    Assert-Status 'FAIL' (Test-PdmN1 $none $pat 'VPN' $pass $fail3)
    Assert-True (Test-PdmRouteIsVpn (Route 'Cisco Secure Client' 'x') $pat)
    Assert-True (-not (Test-PdmRouteIsVpn $none $pat))
}

# ---- N5 rules and hosts parsing ----

Test-Case 'hosts parsing finds exact and FQDN names, ignores comments' {
    $t = "# 192.0.2.1 TESTSRV`r`n192.0.2.9   testsrv   # old`r`n192.0.2.7 other testsrv.example.edu`n  `n10.0.0.1 testsrvx"
    $e = @(Get-PdmHostsEntries $t 'TESTSRV')
    Assert-Equal 2 $e.Count
    Assert-Equal '192.0.2.9' $e[0].Ip
    Assert-Equal '192.0.2.7' $e[1].Ip
    Assert-Equal 0 @(Get-PdmHostsEntries '' 'X').Count
}

function N5 { param([string[]]$addrs, $hosts = @(), $err = $null) [pscustomobject]@{ Name = 'TESTSRV'; Addresses = $addrs; Error = $err; Hosts = $hosts; HostsError = $null } }

Test-Case 'N5 includes IP PASS; none or other IPv4 FAIL; IPv6 only UNKNOWN; hosts reported' {
    Assert-Status 'PASS' (Test-PdmN5 (N5 @('fe80::1', '192.0.2.44')) '192.0.2.44')
    $r = Test-PdmN5 (N5 @() @() 'No such host is known') '192.0.2.44'
    Assert-Status 'FAIL' $r; Assert-Match 'Add this line at the end: 192.0.2.44 TESTSRV' ($r.Fix -join '|')
    Assert-Match 'administrator' ($r.Fix -join ' ')
    $old = @([pscustomobject]@{ Ip = '192.0.2.9'; Line = '192.0.2.9 TESTSRV' })
    $r = Test-PdmN5 (N5 @('192.0.2.9') $old) '192.0.2.44'
    Assert-Status 'FAIL' $r
    Assert-Match 'replace it with: 192.0.2.44 TESTSRV' ($r.Fix -join '|')
    Assert-Match 'Hosts file entries' $r.Evidence
    Assert-Status 'UNKNOWN' (Test-PdmN5 (N5 @('fe80::1')) '192.0.2.44')
}


Test-Case 'N5 resolves only after a failed try is WARN with the hosts fix' {
    $f = N5 @('192.0.2.44')
    $f | Add-Member -NotePropertyName FailedTries -NotePropertyValue @('No such host is known')
    $r = Test-PdmN5 $f '192.0.2.44'
    Assert-Status 'WARN' $r
    Assert-Match 'unreliable' $r.Evidence
    Assert-Match 'Add this line' ($r.Fix -join '|')
    $f.FailedTries = @()
    Assert-Status 'PASS' (Test-PdmN5 $f '192.0.2.44')
}
Test-Case 'N6 rules depend on N3' {
    Assert-Status 'PASS' (Test-PdmN6 (Tcp $true) $pass3)
    $r = Test-PdmN6 (Tcp $false) $pass3
    Assert-Status 'FAIL' $r; Assert-Match 'N5' ($r.Fix -join ' ')
    $r = Test-PdmN6 (Tcp $false) $fail3
    Assert-Status 'FAIL' $r; Assert-Match 'N3' ($r.Fix -join ' ')
}

# ---- Real sockets on loopback ----

Test-Case 'TCP connect succeeds to a listener and fails fast on a closed port' {
    $l = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback, 0)
    $l.Start()
    try {
        $port = $l.LocalEndpoint.Port
        $r = Test-PdmTcpConnect '127.0.0.1' $port 2000 2
        Assert-True $r.Connected
    }
    finally { $l.Stop() }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Test-PdmTcpConnect '127.0.0.1' $port 1000 2
    Assert-True (-not $r.Connected)
    Assert-True ($sw.Elapsed.TotalSeconds -lt 6) 'too slow'
    Assert-Status 'FAIL' (Test-PdmTcpCheck 'N2' $r $false $false 'VPN' 'x')
}

Test-Case 'TCP connect to an unroutable address respects the timeout' {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Test-PdmTcpConnect '192.0.2.1' 9 1000 2
    Assert-True (-not $r.Connected)
    Assert-True ($sw.Elapsed.TotalSeconds -lt 5) ('took ' + $sw.Elapsed.TotalSeconds)
}

Test-Case 'UDP query against a fake SQL Browser on loopback' {
    $server = New-Object System.Net.Sockets.UdpClient (New-Object System.Net.IPEndPoint ([System.Net.IPAddress]::Loopback, 0))
    $port = $server.Client.LocalEndPoint.Port
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
            param($server, $replyText)
            $server.Client.ReceiveTimeout = 5000
            $ep = New-Object System.Net.IPEndPoint ([System.Net.IPAddress]::Any, 0)
            $req = $server.Receive([ref]$ep)
            $body = [System.Text.Encoding]::ASCII.GetBytes($replyText)
            $reply = [byte[]](@([byte]5, [byte]($body.Length % 256), [byte][math]::Floor($body.Length / 256)) + $body)
            [void]$server.Send($reply, $reply.Length, $ep)
            [System.Text.Encoding]::ASCII.GetString($req)
        }).AddArgument($server).AddArgument($goodText)
    $h = $ps.BeginInvoke()
    try {
        $q = Invoke-PdmSqlBrowserQuery '127.0.0.1' $port 'TESTINST' 3000 3
        $seen = $ps.EndInvoke($h)
        Assert-True $q.Replied
        Assert-Equal ([string][char]4 + 'TESTINST' + [char]0) ([string]$seen[0])
        Assert-Status 'PASS' (Test-PdmN4 $q 'TESTINST' 1433 $true)
    }
    finally { $server.Close(); $ps.Dispose() }
}

Test-Case 'UDP query with no responder gives no reply within the timeouts' {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $q = Invoke-PdmSqlBrowserQuery '127.0.0.1' 9 'TESTINST' 500 3
    Assert-True (-not $q.Replied)
    Assert-True ($sw.Elapsed.TotalSeconds -lt 5)
    Assert-Status 'FAIL' (Test-PdmN4 $q 'TESTINST' 1433 $false)
}

Test-Case 'name resolution: localhost resolves; nonsense name fails' {
    $r = Resolve-PdmName 'localhost'
    Assert-True (@($r.Addresses).Count -gt 0)
    $r = Resolve-PdmName 'no-such-host-pdm-test.invalid'
    Assert-Equal 0 @($r.Addresses).Count
    Assert-True ([bool]$r.Error)
    $f = Get-PdmN5Facts 'no-such-host-pdm-test.invalid'
    Assert-Status 'FAIL' (Test-PdmN5 $f '192.0.2.44')
}

Test-Case 'route lookup runs on this machine' {
    $f = Get-PdmRouteFacts '192.0.2.44'
    Assert-True ($f.PSObject.Properties['Found'] -ne $null)
}

Test-Case 'Stage 2 runner records N1..N6 with fake unreachable server' {
    $cfg = New-TestConfig
    $cfg.serverName = 'no-such-host-pdm-test.invalid'
    $s = New-PdmSession -AdminContact 'a' -ComputerName 'pc' -UserName 'u'
    Invoke-PdmStage2 -Config $cfg -Session $s
    Assert-Equal 'N1,N2,N3,N4,N5,N6' ((@($s.Results | ForEach-Object { $_.Id })) -join ',')
    foreach ($r in $s.Results) { Assert-Explained $r }
    foreach ($id in 'N2', 'N3', 'N4', 'N5', 'N6') {
        Assert-Equal 'FAIL' ($s.Results | Where-Object Id -eq $id).Status $id
    }
}

Complete-Tests
