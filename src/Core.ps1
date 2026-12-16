# ============================================================================
#  LuxLens - Core.ps1
#  Findings-Engine, Helferfunktionen und Report-Generator
#  Kompatibel mit Windows PowerShell 5.1
# ============================================================================

$script:Findings     = New-Object System.Collections.ArrayList
$script:RawFiles     = New-Object System.Collections.ArrayList
$script:CheckResults = New-Object System.Collections.ArrayList
$script:ToolVersion  = '1.5.1'
$script:WanLiveLog   = $null   # live log file for the GUI
$script:WanLiveJsonl = $null   # live findings file (JSONL) for the GUI

function Write-LiveFile {
    param([string]$Text)
    if ($script:WanLiveLog) {
        try { Add-Content -LiteralPath $script:WanLiveLog -Value $Text -Encoding UTF8 } catch { }
    }
}

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------
function Write-Log {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO','OK','WARN','ERROR','DEBUG','STEP')][string]$Level = 'INFO'
    )
    $color = switch ($Level) {
        'OK'    { 'Green'  }
        'WARN'  { 'Yellow' }
        'ERROR' { 'Red'    }
        'DEBUG' { 'DarkGray' }
        'STEP'  { 'Cyan'   }
        default { 'Gray'   }
    }
    $prefix = switch ($Level) {
        'OK'    { '[ OK ]' }
        'WARN'  { '[WARN]' }
        'ERROR' { '[ERR ]' }
        'DEBUG' { '[DBG ]' }
        'STEP'  { '[STEP]' }
        default { '[INFO]' }
    }
    Write-Host ("{0} {1}" -f $prefix, $Message) -ForegroundColor $color
    Write-LiveFile ("{0} {1} {2}" -f (Get-Date).ToString('HH:mm:ss'), $prefix, $Message)
}

function Write-Section {
    param([string]$Title)
    Write-Host ''
    Write-Host ('=' * 78) -ForegroundColor DarkCyan
    Write-Host ("  {0}" -f $Title) -ForegroundColor Cyan
    Write-Host ('=' * 78) -ForegroundColor DarkCyan
}

# ---------------------------------------------------------------------------
# Hilfsfunktionen
# ---------------------------------------------------------------------------
function Get-RegValue {
    param([string]$Path, [string]$Name, $Default = $null)
    try {
        if (Test-Path -LiteralPath $Path) {
            $item = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop
            if ($null -ne $item.$Name) { return $item.$Name }
        }
    } catch { }
    return $Default
}

function Test-DotNet48 {
    # .NET Framework 4.8 (Release 528040) oder neuer installiert?
    try {
        $rel = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -Name Release -ErrorAction Stop).Release
        return ([int]$rel -ge 528040)
    } catch {
        return $false
    }
}

function Test-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $p  = New-Object Security.Principal.WindowsPrincipal($id)
        return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Get-CommandSafe {
    param([string]$Name)
    return [bool](Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

function Cut-AtToken {
    # Schneidet Text an einer Wort-/Token-Grenze ab, damit Namen nicht halb
    # zerlegt werden (gekuerzte Namen wie "sebastian." entgehen sonst der
    # Anonymisierung und waeren ein DSGVO-Leck).
    param([string]$Text, [int]$Max)
    if ($null -eq $Text -or $Max -le 0 -or $Text.Length -le $Max) { return $Text }
    $idx = $Text.LastIndexOfAny([char[]]@(' ', "`t", '|', ',', ';', ')', ']'), $Max)
    if ($idx -lt [int]($Max * 0.5)) { return $Text.Substring(0, $Max) }
    return $Text.Substring(0, $idx)
}

function Trunc {
    param([string]$Text, [int]$Max = 400)
    if ($null -eq $Text) { return '' }
    $t = $Text -replace "`r`n", ' | ' -replace "`n", ' | ' -replace "`r", ' | '
    $t = $t.Trim()
    if ($t.Length -gt $Max) { $t = (Cut-AtToken -Text $t -Max $Max) + ' [...]' }
    return $t
}

function Esc {
    # Markdown-sicheres Ersetzen von Pipes/Zeilenumbruechen
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    return ($Text -replace '\|', '/' -replace "`r`n", '<br/>' -replace "`n", '<br/>' -replace "`r", '<br/>')
}

function ConvertTo-JsonSafe {
    param($Object, [int]$Depth = 6)
    try { return ($Object | ConvertTo-Json -Depth $Depth -ErrorAction Stop) }
    catch { return '{"error":"json serialization failed"}' }
}

# ---------------------------------------------------------------------------
# Findings-Engine
# ---------------------------------------------------------------------------
function New-Finding {
    param(
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)]
        [ValidateSet('CRITICAL','HIGH','MEDIUM','LOW','INFO','OK','SKIPPED')]
        [string]$Severity,
        [Parameter(Mandatory)][string]$Title,
        [string]$Detail = '',
        [string]$Evidence = '',
        [string]$Recommendation = '',
        [string[]]$FixCommands = @(),
        [hashtable]$Data = @{}
    )
    return [pscustomobject]@{
        Category      = $Category
        Id            = $Id
        Severity      = $Severity
        Title         = $Title
        Detail        = $Detail
        Evidence      = $Evidence
        Recommendation= $Recommendation
        FixCommands   = @($FixCommands | Where-Object { $_ })
        Data          = $Data
        Timestamp     = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    }
}

function Add-Finding {
    param(
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)]
        [ValidateSet('CRITICAL','HIGH','MEDIUM','LOW','INFO','OK','SKIPPED')]
        [string]$Severity,
        [Parameter(Mandatory)][string]$Title,
        [string]$Detail = '',
        [string]$Evidence = '',
        [string]$Recommendation = '',
        [string[]]$FixCommands = @(),
        [hashtable]$Data = @{}
    )
    $f = New-Finding @PSBoundParameters
    [void]$script:Findings.Add($f)

    $color = switch ($Severity) {
        'CRITICAL' { 'Red'       }
        'HIGH'     { 'DarkYellow'}
        'MEDIUM'   { 'Yellow'    }
        'LOW'      { 'Blue'      }
        'INFO'     { 'Gray'      }
        'OK'       { 'Green'     }
        'SKIPPED'  { 'DarkGray'  }
        default    { 'Gray'      }
    }
    $mark = switch ($Severity) {
        'CRITICAL' { '!!' }
        'HIGH'     { ' !' }
        'MEDIUM'   { ' ~' }
        'LOW'      { ' -' }
        'INFO'     { ' i' }
        'OK'       { ' v' }
        'SKIPPED'  { ' s' }
        default    { ' ?' }
    }
    Write-Host ("   {0} [{1,-8}] {2}" -f $mark, $Severity, $Title) -ForegroundColor $color
    Write-LiveFile ("{0} [{1}] {2}" -f (Get-Date).ToString('HH:mm:ss'), $Severity, $Title)
    if ($script:WanLiveJsonl) {
        try { Add-Content -LiteralPath $script:WanLiveJsonl -Value ($f | ConvertTo-Json -Compress -Depth 4) -Encoding UTF8 } catch { }
    }
    return $f
}

function Invoke-Check {
    param(
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$Script,
        [string]$Id = ''
    )
    Write-Host ''
    Write-Host (">> {0}" -f $Name) -ForegroundColor Cyan
    Write-LiveFile ("{0} >> {1}" -f (Get-Date).ToString('HH:mm:ss'), $Name)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        & $Script
    } catch {
        Add-Finding -Category $Category -Id $(if ($Id) { $Id } else { 'GEN-EXC' }) `
            -Severity 'MEDIUM' `
            -Title ("Check failed: {0}" -f $Name) `
            -Detail ("Exception: {0}" -f $_.Exception.Message) `
            -Evidence (Trunc $_.ScriptStackTrace 800) `
            -Recommendation 'Repeat the check manually or look for the error in the transcript.' | Out-Null
    }
    $sw.Stop()
    [void]$script:CheckResults.Add([pscustomobject]@{
        Name = $Name; Category = $Category; Seconds = [math]::Round($sw.Elapsed.TotalSeconds, 1)
    })
}

# ---------------------------------------------------------------------------
# Rohdaten sichern
# ---------------------------------------------------------------------------
function Save-Raw {
    param(
        [Parameter(Mandatory)][string]$Name,
        [AllowEmptyString()][string]$Content = '',
        [string]$SubDir = '',
        [int]$TruncateChars = 0
    )
    if (-not $script:Ctx -or -not $script:Ctx.RawDir) { return $null }
    if ($TruncateChars -gt 0 -and $Content.Length -gt $TruncateChars) {
        $Content = (Cut-AtToken -Text $Content -Max $TruncateChars) + "`r`n[... truncated ...]"
    }
    $dir = $script:Ctx.RawDir
    if ($SubDir) { $dir = Join-Path $script:Ctx.RawDir $SubDir }
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $safe = ($Name -replace '[\\/:*?"<>|]', '_')
    if ($safe -notmatch '\.txt$') { $safe += '.txt' }
    $path = Join-Path $dir $safe
    try {
        Set-Content -LiteralPath $path -Value $Content -Encoding UTF8
        $len = (Get-Item -LiteralPath $path).Length
    } catch {
        $len = 0
    }
    [void]$script:RawFiles.Add([pscustomobject]@{
        Name = $safe; SubDir = $SubDir; Path = $path; Bytes = $len
    })
    return $path
}

function Invoke-Native {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$Arguments = @(),
        [int]$TimeoutSec = 120
    )
    $result = [pscustomobject]@{ Output = ''; Error = ''; ExitCode = -1; TimedOut = $false }
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $FilePath
        $psi.Arguments = ($Arguments -join ' ')
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutSec * 1000)) {
            try { $p.Kill() } catch { }
            $result.Output = $outTask.Result
            $result.Error = 'TIMEOUT'
            $result.TimedOut = $true
            return $result
        }
        $result.Output = $outTask.Result
        $result.Error  = $errTask.Result
        $result.ExitCode = $p.ExitCode
    } catch {
        $result.Error = $_.Exception.Message
    }
    return $result
}

function Invoke-External {
    # Fuehrt ein Kommando aus und speichert die Ausgabe als Rohdaten
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$Arguments = @(),
        [int]$TimeoutSec = 120,
        [string]$SubDir = 'Commands',
        [int]$TruncateChars = 0
    )
    if (-not (Get-CommandSafe ($FilePath -replace '.*\\', ''))) {
        Write-Log "Command not available: $FilePath" 'DEBUG'
        return $null
    }
    $r = Invoke-Native -FilePath $FilePath -Arguments $Arguments -TimeoutSec $TimeoutSec
    $text = $r.Output
    if ($r.Error -and $r.Error -ne 'TIMEOUT') { $text += "`r`n--- STDERR ---`r`n" + $r.Error }
    if ($r.TimedOut) { $text += "`r`n--- TIMEOUT nach $TimeoutSec s ---" }
    if ($TruncateChars -gt 0 -and $text.Length -gt $TruncateChars) {
        $text = (Cut-AtToken -Text $text -Max $TruncateChars) + "`r`n[... truncated ...]"
    }
    Save-Raw -Name $Name -Content $text -SubDir $SubDir | Out-Null
    return $text
}

# ---------------------------------------------------------------------------
# Ereignisprotokoll-Helfer
# ---------------------------------------------------------------------------
function Get-EventGroupSummary {
    param(
        [Parameter(Mandatory)][string]$LogName,
        [int]$Days = 7,
        [int[]]$Level = @(1, 2),
        [int]$MaxEvents = 3000,
        [int]$Top = 15,
        [int[]]$IdFilter = $null
    )
    $events = $null
    try {
        $filter = @{ LogName = $LogName; StartTime = (Get-Date).AddDays(-1 * $Days) }
        if ($Level -and $Level.Count -gt 0) { $filter.Level = $Level }
        if ($IdFilter -and $IdFilter.Count -gt 0) { $filter.Id = $IdFilter }
        $events = Get-WinEvent -FilterHashtable $filter -MaxEvents $MaxEvents -ErrorAction Stop
    } catch {
        return @()
    }
    if (-not $events) { return @() }

    $groups = $events | Group-Object -Property Id | Sort-Object Count -Descending | Select-Object -First $Top
    $result = @()
    foreach ($g in $groups) {
        $first = $g.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1
        $result += [pscustomobject]@{
            Id            = [int]$g.Name
            Count         = $g.Count
            Provider      = $first.ProviderName
            Level         = $first.LevelDisplayName
            LastWritten   = $first.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')
            SampleMessage = (Trunc $first.Message 450)
        }
    }
    return $result
}

function Save-EventDump {
    param(
        [Parameter(Mandatory)][string]$LogName,
        [int]$Days = 7,
        [int[]]$Level = @(1, 2),
        [int]$MaxEvents = 500,
        [string]$FileName = ''
    )
    $events = $null
    try {
        $filter = @{ LogName = $LogName; StartTime = (Get-Date).AddDays(-1 * $Days) }
        if ($Level -and $Level.Count -gt 0) { $filter.Level = $Level }
        $events = Get-WinEvent -FilterHashtable $filter -MaxEvents $MaxEvents -ErrorAction Stop
    } catch { return }
    if (-not $events) { return }
    $lines = foreach ($e in $events) {
        "{0} | ID {1} | {2} | {3}" -f $e.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss'), $e.Id, $e.ProviderName, (Trunc $e.Message 350)
    }
    if (-not $FileName) { $FileName = ('Events_{0}' -f ($LogName -replace '[\\/]', '_')) }
    Save-Raw -Name $FileName -Content ($lines -join "`r`n") -SubDir 'EventLogs' | Out-Null
}

# Bekannte Ereignis-IDs mit Bewertung (Wissensbasis)
function Get-KnownEventInfo {
    param([int]$EventId, [string]$LogName = '')
    $kb = @{
        '41'    = @{ S = 'HIGH';  T = 'Kernel-Power 41: System was restarted unexpectedly'; R = 'Check for power failure, bluescreen or forced restart (BugCheck 1001, event 6008).' }
        '6008'  = @{ S = 'HIGH';  T = 'Unexpected shutdown (6008)'; R = 'Check whether power supply, hardware or updates forced the restart.' }
        '6005'  = @{ S = 'INFO';  T = 'Event log service started (6005 = system boot)'; R = 'For the uptime/restart history.' }
        '6006'  = @{ S = 'INFO';  T = 'Event log service stopped (6006 = clean shutdown)'; R = 'For the restart history.' }
        '1001'  = @{ S = 'HIGH';  T = 'BugCheck / crash (1001)'; R = 'Analyze MEMORY.DMP or the minidump, check drivers/updates.' }
        '7'     = @{ S = 'CRITICAL'; T = 'Disk controller error (Disk 7)'; R = 'Check hard disk/controller/cables, verify backups.' }
        '51'    = @{ S = 'CRITICAL'; T = 'Write errors on disk (Disk 51)'; R = 'Check disk hardware (SMART/PhysicalDisk health), replace if necessary.' }
        '55'    = @{ S = 'CRITICAL'; T = 'NTFS file system error (55)'; R = 'Run chkdsk, check the disk.' }
        '129'   = @{ S = 'HIGH';  T = 'Storage driver reset (129)'; R = 'Update the storage controller driver/firmware.' }
        '153'   = @{ S = 'MEDIUM'; T = 'I/O operation delayed/retry (153)'; R = 'Check storage performance (latencies).' }
        '2019'  = @{ S = 'HIGH';  T = 'Server memory leak (Srv 2019)'; R = 'Check nonpaged pool usage, investigate drivers/SMB clients.' }
        '2020'  = @{ S = 'MEDIUM'; T = 'Paged pool low (Srv 2020)'; R = 'Analyze memory usage.' }
        '2022'  = @{ S = 'MEDIUM'; T = 'SMB server could not provide all connections'; R = 'Check maximum connections/session limit.' }
        '5719'  = @{ S = 'HIGH';  T = 'NETLOGON: No domain controller reachable (5719)'; R = 'Check network/DNS/event log of the DC, test the secure channel.' }
        '5805'  = @{ S = 'HIGH';  T = 'NETLOGON: Logon/computer account authentication failed (5805)'; R = 'Reset the computer account password (Reset-ComputerMachinePassword) or check the domain join.' }
        '3210'  = @{ S = 'HIGH';  T = 'NETLOGON: Secure password could not be reconciled with the DC'; R = 'Repair the secure channel.' }
        '1057'  = @{ S = 'MEDIUM'; T = 'Group Policy: object could not be read (1057)'; R = 'Check SYSVOL replication and GPO permissions.' }
        '1058'  = @{ S = 'MEDIUM'; T = 'Group Policy: gpt.ini could not be read (1058)'; R = 'Check SYSVOL access/DFS-R replication.' }
        '36'    = @{ S = 'MEDIUM'; T = 'W32Time: Time synchronization failed (36)'; R = 'Configure the time source (w32tm /configuration), firewall UDP 123.' }
        '47'    = @{ S = 'MEDIUM'; T = 'W32Time: No time source configured'; R = 'w32tm /config /manualpeerlist:<source> /syncfromflags:manual' }
        '50'    = @{ S = 'MEDIUM'; T = 'W32Time: Time difference too large'; R = 'Check time synchronization (Kerberos only tolerates +/- 5 min).' }
        '7000'  = @{ S = 'HIGH';  T = 'Service could not be started (7000)'; R = 'Check the service dependencies and logon credentials.' }
        '7001'  = @{ S = 'HIGH';  T = 'A dependent service could not be started (7001)'; R = 'Check dependencies.' }
        '7009'  = @{ S = 'HIGH';  T = 'Timeout while starting a service (7009)'; R = 'Start the service manually, look up the error message.' }
        '7011'  = @{ S = 'HIGH';  T = 'Timeout in service response (7011)'; R = 'Service hangs - check restart/update of the service.' }
        '7022'  = @{ S = 'HIGH';  T = 'Service hangs at startup (7022)'; R = 'Analyze the service and its dependencies.' }
        '7023'  = @{ S = 'MEDIUM'; T = 'Service terminated with an error (7023)'; R = 'Look for error details in the event text.' }
        '7024'  = @{ S = 'MEDIUM'; T = 'Service terminated with service-specific error (7024)'; R = 'Look up the service error code.' }
        '7026'  = @{ S = 'MEDIUM'; T = 'Startup driver could not be loaded (7026)'; R = 'Remove unneeded startup drivers (msconfig/services).' }
        '7031'  = @{ S = 'HIGH';  T = 'Service terminated unexpectedly (7031)'; R = 'Analyze service crashes (7031/7034), save dumps.' }
        '7034'  = @{ S = 'HIGH';  T = 'Service terminated unexpectedly (7034)'; R = 'Analyze service crashes.' }
        '4625'  = @{ S = 'MEDIUM'; T = 'Failed logon (4625)'; R = 'In case of frequent failures: check for brute force/password problems.' }
        '4740'  = @{ S = 'MEDIUM'; T = 'Account locked out (4740)'; R = 'Check the lockout source (source PC), unlock the account.' }
        '4771'  = @{ S = 'MEDIUM'; T = 'Kerberos pre-authentication failed (4771)'; R = 'Check the client password/time synchronization.' }
        '4768'  = @{ S = 'INFO';  T = 'Kerberos TGT request (4768)'; R = 'In case of error codes: check the Kerberos infrastructure.' }
        '2213'  = @{ S = 'HIGH';  T = 'DFS-R: Replication stopped (2213)'; R = 'Resume DFS-R with "wmic /namespace:\\root\microsoftdfs path dfsrVolumeConfig where volumeGuid=... call resume".' }
        '4012'  = @{ S = 'CRITICAL'; T = 'DFS-R: Replication stopped due to offline time (4012)'; R = 'SYSVOL/DFS-R initialization required - no automatic repair.' }
        '5002'  = @{ S = 'HIGH';  T = 'DFS-R: Connection error (5002)'; R = 'Check RPC/ports/firewall between the DCs.' }
        '4'     = @{ S = 'INFO';  T = 'Backup operation successful (backup event 4)'; R = 'Document the backup history.' }
        '20'    = @{ S = 'HIGH';  T = 'Windows Update: Installation failed (WU 20/43)'; R = 'Look up the error code, check WSUS reachability, run DISM/SFC.' }
        '43'    = @{ S = 'HIGH';  T = 'Windows Update: Installation failed (43)'; R = 'Analyze the update error code.' }
        '1000'  = @{ S = 'MEDIUM'; T = 'Application crashed (Application Error 1000)'; R = 'Update/reinstall the affected application, analyze the dump.' }
        'Application/1001' = @{ S = 'MEDIUM'; T = 'Error report for crash (Application 1001)'; R = 'Check the error report summary.' }
        'Application/1000' = @{ S = 'MEDIUM'; T = 'Application crashed (Application Error 1000)'; R = 'Update/reinstall the affected application, analyze the dump.' }
        '10016' = @{ S = 'LOW';   T = 'DCOM permission error (10016)'; R = 'Usually harmless; only fix in case of concrete functional problems.' }
        '1056'  = @{ S = 'LOW';   T = 'DHCP: configuration problem (1056)'; R = 'Check DHCP settings.' }
        '1796'  = @{ S = 'HIGH';  T = 'LDAP signing is not enforced (1796/1797)'; R = 'Configure LDAPServerIntegrity=2 and LdapEnforceChannelBinding.' }
    }
    $k = [string]$EventId
    if ($LogName -and $kb.ContainsKey("$LogName/$k")) { return $kb["$LogName/$k"] }
    if ($kb.ContainsKey($k)) { return $kb[$k] }
    return $null
}

# ---------------------------------------------------------------------------
# Systemkontext
# ---------------------------------------------------------------------------
function Get-SystemContext {
    $os   = Get-CimInstance -ClassName Win32_OperatingSystem
    $cs   = Get-CimInstance -ClassName Win32_ComputerSystem
    $bios = Get-CimInstance -ClassName Win32_BIOS
    $cpu  = Get-CimInstance -ClassName Win32_Processor | Select-Object -First 1

    $domainRoleNames = @('Standalone Workstation','Member Workstation','Standalone Server','Member Server','Backup Domain Controller','Primary Domain Controller')
    $roleIdx = [int]$cs.DomainRole

    $ips = @()
    try {
        $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -ne '127.0.0.1' -and $_.PrefixOrigin -ne 'WellKnown' } |
            Select-Object -ExpandProperty IPAddress)
    } catch {
        $ips = @('127.0.0.1')
    }

    $ctx = [pscustomobject]@{
        Hostname        = $env:COMPUTERNAME
        Domain          = $cs.Domain
        PartOfDomain    = $cs.PartOfDomain
        DomainRole      = $roleIdx
        DomainRoleName  = $domainRoleNames[$roleIdx]
        IsDomainController = ($roleIdx -ge 4)
        OS              = $os.Caption
        OSVersion       = $os.Version
        BuildNumber     = $os.BuildNumber
        OSInstallDate   = $os.InstallDate.ToString('yyyy-MM-dd')
        LastBoot        = $os.LastBootUpTime
        UptimeDays      = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalDays, 1)
        Manufacturer    = $cs.Manufacturer
        Model           = $cs.Model
        SerialNumber    = $bios.SerialNumber
        CPU             = $cpu.Name
        CPUCores        = $cpu.NumberOfCores
        CPULogical      = $cpu.NumberOfLogicalProcessors
        TotalRAM_GB     = [math]::Round($cs.TotalPhysicalMemory / 1GB, 2)
        FreeRAM_GB      = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
        TimeZone        = (Get-TimeZone).Id
        CurrentUser     = "$env:USERDOMAIN\$env:USERNAME"
        PSVersion       = $PSVersionTable.PSVersion.ToString()
        IsAdmin         = Test-IsAdmin
        IPAddresses     = $ips
        IsVirtual       = ($cs.Model -match 'Virtual|VMware|Hyper-V|KVM|VirtualBox|QEMU|Xen' -or $cs.Manufacturer -match 'VMware|Microsoft Corporation|QEMU|Xen')
        AnalyzedAt      = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        ToolVersion     = $script:ToolVersion
        RawDir          = $null
        OutDir          = $null
    }
    return $ctx
}

# ---------------------------------------------------------------------------
# Report-Generator
# ---------------------------------------------------------------------------
function Get-SeverityRank {
    param([string]$Severity)
    switch ($Severity) {
        'CRITICAL' { 0 }
        'HIGH'     { 1 }
        'MEDIUM'   { 2 }
        'LOW'      { 3 }
        'INFO'     { 4 }
        'OK'       { 5 }
        'SKIPPED'  { 6 }
        default    { 7 }
    }
}

function Get-SeverityIcon {
    param([string]$Severity)
    switch ($Severity) {
        'CRITICAL' { '&#128308;' }
        'HIGH'     { '&#128992;' }
        'MEDIUM'   { '&#128993;' }
        'LOW'      { '&#128309;' }
        'INFO'     { '&#9898;'   }
        'OK'       { '&#9989;'   }
        'SKIPPED'  { '&#9193;'   }
        default    { '&#10067;'  }
    }
}

function Write-AiReport {
    param([Parameter(Mandatory)][string]$Path)

    $sb = New-Object System.Text.StringBuilder
    $findings = @($script:Findings)
    $sorted = $findings | Sort-Object @{Expression = { Get-SeverityRank $_.Severity }}, Category, Title

    $counts = $findings | Group-Object Severity | ForEach-Object { @{ $_.Name = $_.Count } }
    $bySev = @{}
    foreach ($f in $findings) { $bySev[$f.Severity] = 1 + $bySev[$f.Severity] }

    [void]$sb.AppendLine('# Windows Analysis Report - LuxLens v' + $script:ToolVersion)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('> This report is intended as AI input. It contains all collected findings,')
    [void]$sb.AppendLine('> evidence, raw data excerpts and repair suggestions. Raw data is in the ``RawExports\`` folder.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## 1. System Profile')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Property | Value |')
    [void]$sb.AppendLine('|---|---|')
    $c = $script:Ctx
    [void]$sb.AppendLine(('| Hostname | {0} |' -f $c.Hostname))
    [void]$sb.AppendLine(('| Domain/Workgroup | {0} ({1}) |' -f $c.Domain, $c.DomainRoleName))
    [void]$sb.AppendLine(('| Operating System | {0} (Build {1}) |' -f $c.OS, $c.BuildNumber))
    [void]$sb.AppendLine(('| Installed on | {0} |' -f $c.OSInstallDate))
    [void]$sb.AppendLine(('| Last Boot | {0} (vor {1} Tagen) |' -f $c.LastBoot.ToString('yyyy-MM-dd HH:mm:ss'), $c.UptimeDays))
    [void]$sb.AppendLine(('| Hardware | {0} {1} |' -f $c.Manufacturer, $c.Model))
    [void]$sb.AppendLine(('| CPU | {0} ({1} Kerne / {2} Threads) |' -f $c.CPU, $c.CPUCores, $c.CPULogical))
    [void]$sb.AppendLine(('| Total RAM | {0} GB |' -f $c.TotalRAM_GB))
    [void]$sb.AppendLine(('| Time Zone | {0} |' -f $c.TimeZone))
    [void]$sb.AppendLine(('| IP Addresses | {0} |' -f ($c.IPAddresses -join ', ')))
    [void]$sb.AppendLine(('| Running elevated (admin) | {0} |' -f $c.IsAdmin))
    [void]$sb.AppendLine(('| PowerShell | {0} |' -f $c.PSVersion))
    [void]$sb.AppendLine(('| Analysis Created | {0} |' -f $c.AnalyzedAt))
    [void]$sb.AppendLine('')

    [void]$sb.AppendLine('## 2. Summary')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Severity | Count |')
    [void]$sb.AppendLine('|---|---|')
    foreach ($sev in @('CRITICAL','HIGH','MEDIUM','LOW','INFO','OK','SKIPPED')) {
        $n = 0; if ($bySev.ContainsKey($sev)) { $n = $bySev[$sev] }
        [void]$sb.AppendLine(('| {0} {1} | {2} |' -f (Get-SeverityIcon $sev), $sev, $n))
    }
    [void]$sb.AppendLine('')

    $top = @($sorted | Where-Object { $_.Severity -in @('CRITICAL','HIGH','MEDIUM') })
    [void]$sb.AppendLine('### Priorities (CRITICAL / HIGH / MEDIUM)')
    [void]$sb.AppendLine('')
    if ($top.Count -eq 0) {
        [void]$sb.AppendLine('_No critical or notable problems found._')
        [void]$sb.AppendLine('')
    } else {
        [void]$sb.AppendLine('| # | Severity | Category | Title | Short Recommendation |')
        [void]$sb.AppendLine('|---|---|---|---|---|')
        $i = 1
        foreach ($f in $top) {
            [void]$sb.AppendLine(('| {0} | {1} {2} | {3} | {4} | {5} |' -f $i, (Get-SeverityIcon $f.Severity), $f.Severity, $f.Category, (Esc $f.Title), (Esc (Trunc $f.Recommendation 160))))
            $i++
        }
        [void]$sb.AppendLine('')
    }

    [void]$sb.AppendLine('## 3. Detailed Findings by Category')
    [void]$sb.AppendLine('')
    $categories = @($sorted | Select-Object -ExpandProperty Category -Unique | Sort-Object)
    foreach ($cat in $categories) {
        [void]$sb.AppendLine(('### {0}' -f $cat))
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('| ID | Severity | Title | Details / Evidence | Recommendation | Fix Commands |')
        [void]$sb.AppendLine('|---|---|---|---|---|---|')
        foreach ($f in @($sorted | Where-Object { $_.Category -eq $cat })) {
            $detailText = $f.Detail
            if ($f.Evidence) {
                if ($detailText) { $detailText += '<br/>**Evidence:** ' } else { $detailText = '**Evidence:** ' }
                $detailText += $f.Evidence
            }
            if (-not $detailText) { $detailText = '-' }
            $fix = '-'
            if ($f.FixCommands -and $f.FixCommands.Count -gt 0) {
                $fix = ($f.FixCommands | ForEach-Object { '`' + ($_ -replace '`', '') + '`' }) -join '<br/>'
            }
            [void]$sb.AppendLine(('| {0} | {1} {2} | {3} | {4} | {5} | {6} |' -f $f.Id, (Get-SeverityIcon $f.Severity), $f.Severity, (Esc $f.Title), (Esc (Trunc $detailText 900)), (Esc (Trunc $f.Recommendation 500)), $fix))
        }
        [void]$sb.AppendLine('')
    }

    [void]$sb.AppendLine('## 4. Raw Data Excerpts (truncated)')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('Complete files: {0} files in the ``RawExports\`` folder (see appendix).' -f @($script:RawFiles).Count))
    [void]$sb.AppendLine('')
    $rawToShow = @($script:RawFiles) | Select-Object -First 25
    foreach ($r in $rawToShow) {
        $content = ''
        try { $content = Get-Content -LiteralPath $r.Path -Raw -ErrorAction Stop } catch { }
        if ($content) {
            $preview = $content
            if ($preview.Length -gt 2500) { $preview = (Cut-AtToken -Text $preview -Max 2500) + "`r`n[... truncated ...]" }
            [void]$sb.AppendLine(('#### {0}' -f ($r.SubDir + '/' + $r.Name).TrimStart('/')))
            [void]$sb.AppendLine('')
            [void]$sb.AppendLine('```')
            [void]$sb.AppendLine($preview.TrimEnd())
            [void]$sb.AppendLine('```')
            [void]$sb.AppendLine('')
        }
    }

    [void]$sb.AppendLine('## 5. Appendix: Collected Raw Data')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| File | Subdirectory | Size (Bytes) |')
    [void]$sb.AppendLine('|---|---|---|')
    foreach ($r in @($script:RawFiles) | Sort-Object SubDir, Name) {
        [void]$sb.AppendLine(('| {0} | {1} | {2} |' -f $r.Name, $r.SubDir, $r.Bytes))
    }
    [void]$sb.AppendLine('')

    [void]$sb.AppendLine('## 6. List of Executed Checks')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Check | Category | Duration (s) |')
    [void]$sb.AppendLine('|---|---|---|')
    foreach ($r in @($script:CheckResults)) {
        [void]$sb.AppendLine(('| {0} | {1} | {2} |' -f $r.Name, $r.Category, $r.Seconds))
    }
    [void]$sb.AppendLine('')

    [void]$sb.AppendLine('## 7. Instructions for the AI Analysis')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('```text')
    [void]$sb.AppendLine('You are an experienced Windows server administrator (AD/domain, RDP/RDS, SQL Server, SAP Business One).')
    [void]$sb.AppendLine('Analyze the analysis report of a Windows server above:')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Data protection note: names and addresses may be pseudonyms (HOST-01, USER-01,')
    [void]$sb.AppendLine('DOMAIN-01, IP-01 ...). Treat them as placeholders for the real values - never try')
    [void]$sb.AppendLine('to resolve them and never invent real-looking names in your answer.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('1. Start with the "Performance verdict" (category Performance) if present - it')
    [void]$sb.AppendLine('   answers WHY the system feels slow for users. Treat it as the lead finding.')
    [void]$sb.AppendLine('2. List ALL CRITICAL/HIGH/MEDIUM problems prioritized by urgency. For user-facing')
    [void]$sb.AppendLine('   slowness: performance findings first, then security and availability.')
    [void]$sb.AppendLine('3. Give a short root-cause hypothesis for each problem based on the evidence.')
    [void]$sb.AppendLine('4. Create a concrete repair plan with exact PowerShell commands (step by step, safe, reversible).')
    [void]$sb.AppendLine('5. Identify connections between findings (e.g. time drift -> Kerberos errors -> RDP')
    [void]$sb.AppendLine('   login failure; disk latency -> slow logons and slow SQL) and address root causes')
    [void]$sb.AppendLine('   before symptoms.')
    [void]$sb.AppendLine('6. Use the Deep Scan findings (category DeepScan) and the measurement evidence as')
    [void]$sb.AppendLine('   supporting depth; quote measured numbers when arguing.')
    [void]$sb.AppendLine('7. Point out missing information that is needed for further troubleshooting,')
    [void]$sb.AppendLine('   and name the exact command/file that is required for it.')
    [void]$sb.AppendLine('8. Answer in English. Format as a table: Priority | Problem | Cause | Action | Command.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('If more raw data is needed: see appendix "Raw Data" and the RawExports\ folder.')
    [void]$sb.AppendLine('```')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('_Automatically generated by LuxLens v' + $script:ToolVersion + ' on ' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '._')

    Set-Content -LiteralPath $Path -Value $sb.ToString() -Encoding UTF8
}

function Write-JsonReport {
    param([Parameter(Mandatory)][string]$Path)
    $report = [pscustomobject]@{
        Tool        = 'LuxLens'
        Version     = $script:ToolVersion
        GeneratedAt = (Get-Date).ToString('o')
        Context     = $script:Ctx
        Findings    = @($script:Findings)
        Checks      = @($script:CheckResults)
        RawFiles    = @($script:RawFiles)
    }
    Set-Content -LiteralPath $Path -Value (ConvertTo-JsonSafe $report 8) -Encoding UTF8
}

function Write-ConsoleSummary {
    param([string]$ReportPath, [string]$JsonPath)
    Write-Section 'SUMMARY'

    $bySev = @{}
    foreach ($f in @($script:Findings)) { $bySev[$f.Severity] = 1 + $bySev[$f.Severity] }

    Write-Host ''
    foreach ($sev in @('CRITICAL','HIGH','MEDIUM','LOW','INFO','OK','SKIPPED')) {
        $n = 0; if ($bySev.ContainsKey($sev)) { $n = $bySev[$sev] }
        $color = switch ($sev) {
            'CRITICAL' { 'Red' } 'HIGH' { 'DarkYellow' } 'MEDIUM' { 'Yellow' }
            'LOW' { 'Blue' } 'INFO' { 'Gray' } 'OK' { 'Green' } default { 'DarkGray' }
        }
        Write-Host ("   {0,-9}: {1}" -f $sev, $n) -ForegroundColor $color
    }

    $crit = @($script:Findings | Where-Object { $_.Severity -in @('CRITICAL','HIGH') })
    if ($crit.Count -gt 0) {
        Write-Host ''
        Write-Host '   Urgent items:' -ForegroundColor White
        foreach ($f in ($crit | Select-Object -First 12)) {
            Write-Host ("     [{0,-8}] {1}" -f $f.Severity, $f.Title) -ForegroundColor $(if ($f.Severity -eq 'CRITICAL') { 'Red' } else { 'DarkYellow' })
        }
    } else {
        Write-Host ''
        Write-Host '   No critical or notable problems found.' -ForegroundColor Green
    }

    Write-Host ''
    Write-Host ('   Bericht : ' + $ReportPath) -ForegroundColor White
    Write-Host ('   JSON    : ' + $JsonPath) -ForegroundColor White
    Write-Host ('   Raw data: ' + $script:Ctx.RawDir) -ForegroundColor White
    Write-Host ''
}
