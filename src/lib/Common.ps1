# Common helpers: console input/output, timeouts, registry and file reads.
# Everything here only reads. Nothing changes the system.

$script:PdmToolVersion = '0.1.0'

function Write-PdmLine {
    param([string]$Text = '', [string]$Color = '')
    if ($Color) { Write-Host $Text -ForegroundColor $Color } else { Write-Host $Text }
}

function Read-PdmLine {
    param([string]$Prompt = '')
    return (Read-Host -Prompt $Prompt)
}

# Asks until the user types one of the option keys. Returns the key in upper case.
# $Options is an ordered list of @{ Key = '1'; Text = '...' }.
function Read-PdmChoice {
    param([string]$Question, [object[]]$Options)
    $nullAnswers = 0
    while ($true) {
        Write-PdmLine ''
        Write-PdmLine $Question
        foreach ($o in $Options) { Write-PdmLine ('  {0}) {1}' -f $o.Key, $o.Text) }
        $answer = Read-PdmLine 'Type your choice and press Enter'
        if ($null -eq $answer) {
            # End of input (no console). Stop rather than loop forever.
            $nullAnswers++
            if ($nullAnswers -ge 3) { throw 'No keyboard input is available.' }
            $answer = ''
        }
        $answer = $answer.Trim().ToUpperInvariant()
        foreach ($o in $Options) {
            if ($answer -eq ([string]$o.Key).ToUpperInvariant()) { return $answer }
        }
        Write-PdmLine 'That is not one of the choices. Please try again.' 'Yellow'
    }
}

function Read-PdmYesNo {
    param([string]$Question)
    $a = Read-PdmChoice -Question $Question -Options @(
        @{ Key = 'Y'; Text = 'Yes' },
        @{ Key = 'N'; Text = 'No' })
    return ($a -eq 'Y')
}

function Wait-PdmEnter {
    param([string]$Prompt = 'Press Enter to continue')
    [void](Read-PdmLine $Prompt)
}

function ConvertTo-PdmWindowsPath {
    param([string]$Path)
    if ($null -eq $Path) { return $null }
    return $Path.Replace('/', '\')
}

# Runs a self-contained script block in a separate runspace and gives up after
# the timeout. The script block cannot see functions defined in this file.
function Invoke-PdmWithTimeout {
    param(
        [Parameter(Mandatory = $true)][scriptblock]$ScriptBlock,
        [object[]]$ArgumentList = @(),
        [int]$TimeoutSeconds = 10
    )
    $ps = [PowerShell]::Create()
    $timedOut = $false
    try {
        [void]$ps.AddScript($ScriptBlock.ToString())
        foreach ($a in $ArgumentList) { [void]$ps.AddArgument($a) }
        $handle = $ps.BeginInvoke()
        if (-not $handle.AsyncWaitHandle.WaitOne($TimeoutSeconds * 1000)) {
            $timedOut = $true
            [void]$ps.BeginStop($null, $null)
            throw ('Timed out after {0} seconds' -f $TimeoutSeconds)
        }
        $out = $ps.EndInvoke($handle)
        if ($ps.Streams.Error.Count -gt 0) {
            throw $ps.Streams.Error[0].Exception
        }
        return , @($out)
    }
    finally {
        if (-not $timedOut) { $ps.Dispose() }
    }
}

# Starts a program without a window, captures its output and kills it after
# the timeout. Never use this for anything that asks for a password.
function Invoke-PdmProcess {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string]$Arguments = '',
        [int]$TimeoutSeconds = 15
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    try {
        $p.StandardInput.Close()
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutSeconds * 1000)) {
            try { $p.Kill() } catch { }
            return [pscustomobject]@{ TimedOut = $true; ExitCode = $null; StdOut = ''; StdErr = '' }
        }
        $p.WaitForExit()
        return [pscustomobject]@{
            TimedOut = $false
            ExitCode = $p.ExitCode
            StdOut   = $outTask.Result
            StdErr   = $errTask.Result
        }
    }
    finally { $p.Dispose() }
}

# Reads one registry value. Returns $null if the key or value is absent.
function Get-PdmRegValue {
    param([string]$Path, [string]$Name)
    try {
        $item = Get-Item -LiteralPath $Path -ErrorAction Stop
        return $item.GetValue($Name, $null)
    }
    catch { return $null }
}

function Test-PdmRegKey {
    param([string]$Path)
    return [bool](Test-Path -LiteralPath $Path)
}

function Get-PdmFileVersion {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $vi = (Get-Item -LiteralPath $Path).VersionInfo
    return [pscustomobject]@{
        FileMajor    = $vi.FileMajorPart
        FileMinor    = $vi.FileMinorPart
        FileBuild    = $vi.FileBuildPart
        FilePrivate  = $vi.FilePrivatePart
        ProductMajor = $vi.ProductMajorPart
        ProductMinor = $vi.ProductMinorPart
        ProductBuild = $vi.ProductBuildPart
        Text         = ('{0}.{1}.{2}.{3}' -f $vi.FileMajorPart, $vi.FileMinorPart, $vi.FileBuildPart, $vi.FilePrivatePart)
    }
}

function Test-PdmIPv4 {
    param([string]$Text)
    if ($null -eq $Text) { return $false }
    if ($Text -notmatch '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$') { return $false }
    foreach ($i in 1..4) {
        $part = $Matches[$i]
        if ($part.Length -gt 1 -and $part.StartsWith('0')) { return $false }
        if ([int]$part -gt 255) { return $false }
    }
    return $true
}

# True when the checker runs from inside a ZIP: either a path through a .zip
# file, or the Temp<n>_<name>.zip folder Explorer uses when a file inside an
# unextracted ZIP is opened.
function Test-PdmInsideZip {
    param([string]$Path)
    if (-not $Path) { return $false }
    foreach ($part in $Path.Split('\')) {
        if ($part -match '\.zip$') { return $true }
    }
    return $false
}
