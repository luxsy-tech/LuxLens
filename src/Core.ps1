# ============================================================================
#  LuxLens - Core.ps1
#  Findings-Engine, Helferfunktionen und Report-Generator
#  Kompatibel mit Windows PowerShell 5.1
# ============================================================================

$script:Findings     = New-Object System.Collections.ArrayList
$script:RawFiles     = New-Object System.Collections.ArrayList
$script:CheckResults = New-Object System.Collections.ArrayList
$script:ToolVersion  = '2.5.0'
$script:WanLiveLog   = $null   # Live-Protokolldatei fuer die GUI
$script:WanLiveJsonl = $null   # Live-Befundedatei (JSONL) fuer die GUI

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

function Trunc {
    param([string]$Text, [int]$Max = 400)
    if ($null -eq $Text) { return '' }
    $t = $Text -replace "`r`n", ' | ' -replace "`n", ' | ' -replace "`r", ' | '
    $t = $t.Trim()
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max) + ' [...]' }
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
            -Title ("Pruefung fehlgeschlagen: {0}" -f $Name) `
            -Detail ("Exception: {0}" -f $_.Exception.Message) `
            -Evidence (Trunc $_.ScriptStackTrace 800) `
            -Recommendation 'Pruefung manuell nachholen oder Fehler im Transcript suchen.' | Out-Null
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
        $Content = $Content.Substring(0, $TruncateChars) + "`r`n[... gekuerzt ...]"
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
        Write-Log "Kommando nicht verfuegbar: $FilePath" 'DEBUG'
        return $null
    }
    $r = Invoke-Native -FilePath $FilePath -Arguments $Arguments -TimeoutSec $TimeoutSec
    $text = $r.Output
    if ($r.Error -and $r.Error -ne 'TIMEOUT') { $text += "`r`n--- STDERR ---`r`n" + $r.Error }
    if ($r.TimedOut) { $text += "`r`n--- TIMEOUT nach $TimeoutSec s ---" }
    if ($TruncateChars -gt 0 -and $text.Length -gt $TruncateChars) {
        $text = $text.Substring(0, $TruncateChars) + "`r`n[... gekuerzt ...]"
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
        '41'    = @{ S = 'HIGH';  T = 'Kernel-Power 41: System wurde unerwartet neu gestartet'; R = 'Stromausfall, Bluescreen oder erzwungener Neustart pruefen (BugCheck 1001, Ereignis 6008).' }
        '6008'  = @{ S = 'HIGH';  T = 'Unerwartetes Herunterfahren (6008)'; R = 'Ueberpruefen, ob Stromversorgung, Hardware oder Updates den Neustart erzwungen haben.' }
        '6005'  = @{ S = 'INFO';  T = 'Ereignisprotokolldienst gestartet (6005 = Systemstart)'; R = 'Zur Uptime-/Neustarthistorie.' }
        '6006'  = @{ S = 'INFO';  T = 'Ereignisprotokolldienst beendet (6006 = sauberes Herunterfahren)'; R = 'Zur Neustarthistorie.' }
        '1001'  = @{ S = 'HIGH';  T = 'BugCheck / Absturz (1001)'; R = 'MEMORY.DMP bzw. Minidump analysieren, Treiber/Updates pruefen.' }
        '7'     = @{ S = 'CRITICAL'; T = 'Datentraeger-Controller Fehler (Disk 7)'; R = 'Festplatte/Controller/Kabel pruefen, Backups verifizieren.' }
        '51'    = @{ S = 'CRITICAL'; T = 'Schreibfehler auf Datentraeger (Disk 51)'; R = 'Datentraeger-Hardware pruefen (SMART/PhysicalDisk Health), ggf. ersetzen.' }
        '55'    = @{ S = 'CRITICAL'; T = 'NTFS-Dateisystemfehler (55)'; R = 'chkdsk ausfuehren, Datentraeger pruefen.' }
        '129'   = @{ S = 'HIGH';  T = 'Reset eines Storage-Treibers (129)'; R = 'Treiber/Firmware des Storage-Controllers aktualisieren.' }
        '153'   = @{ S = 'MEDIUM'; T = 'IO-Operation verzögert/retry (153)'; R = 'Storage-Performance (Latenzen) pruefen.' }
        '2019'  = @{ S = 'HIGH';  T = 'Server-Speicherleck (Srv 2019)'; R = 'Nonpaged-Pool-Auslastung pruefen, Treiber/SMB-Clients untersuchen.' }
        '2020'  = @{ S = 'MEDIUM'; T = 'Paged-Pool knapp (Srv 2020)'; R = 'Speicherverbrauch analysieren.' }
        '2022'  = @{ S = 'MEDIUM'; T = 'SMB-Server konnte nicht alle Verbindungen bereitstellen'; R = 'Maximalverbindungen/Sitzungslimit pruefen.' }
        '5719'  = @{ S = 'HIGH';  T = 'NETLOGON: Kein Domänencontroller erreichbar (5719)'; R = 'Netzwerk/DNS/Ereignisprotokoll des DC pruefen, sicheren Kanal (Secure Channel) testen.' }
        '5805'  = @{ S = 'HIGH';  T = 'NETLOGON: Anmelde-/Computerkonto-Authentifizierung fehlgeschlagen (5805)'; R = 'Computerkonto-Passwort neu setzen (Reset-ComputerMachinePassword) oder Domänenbeitritt pruefen.' }
        '3210'  = @{ S = 'HIGH';  T = 'NETLOGON: Sicheres Passwort konnte nicht mit DC abgeglichen werden'; R = 'Secure Channel reparieren.' }
        '1057'  = @{ S = 'MEDIUM'; T = 'Gruppenrichtlinien: Objekt konnte nicht gelesen werden (1057)'; R = 'SYSVOL-Replikation und Berechtigungen der GPO pruefen.' }
        '1058'  = @{ S = 'MEDIUM'; T = 'Gruppenrichtlinien: gpt.ini konnte nicht gelesen werden (1058)'; R = 'SYSVOL-Zugriff/DFS-R replikation pruefen.' }
        '36'    = @{ S = 'MEDIUM'; T = 'W32Time: Zeitabgleich fehlgeschlagen (36)'; R = 'Zeitquelle konfigurieren (w32tm /configuration), Firewall UDP 123.' }
        '47'    = @{ S = 'MEDIUM'; T = 'W32Time: Keine Zeitquelle konfiguriert'; R = 'w32tm /config /manualpeerlist:<Quelle> /syncfromflags:manual' }
        '50'    = @{ S = 'MEDIUM'; T = 'W32Time: Zeitdifferenz zu gross'; R = 'Zeitsynchronisation pruefen (Kerberos toleriert nur +/- 5 Min).' }
        '7000'  = @{ S = 'HIGH';  T = 'Dienst konnte nicht gestartet werden (7000)'; R = 'Abhaengigkeiten und Anmeldedaten des Dienstes pruefen.' }
        '7001'  = @{ S = 'HIGH';  T = 'Abhaengiger Dienst konnte nicht gestartet werden (7001)'; R = 'Abhaengigkeiten pruefen.' }
        '7009'  = @{ S = 'HIGH';  T = 'Zeitueberschreitung beim Start eines Dienstes (7009)'; R = 'Dienst manuell starten, Fehlermeldung suchen.' }
        '7011'  = @{ S = 'HIGH';  T = 'Zeitueberschreitung bei Dienstantwort (7011)'; R = 'Dienst haengt - Neustart/Update des Dienstes pruefen.' }
        '7022'  = @{ S = 'HIGH';  T = 'Dienst haengt beim Start (7022)'; R = 'Dienst und Abhaengigkeiten analysieren.' }
        '7023'  = @{ S = 'MEDIUM'; T = 'Dienst wurde mit Fehler beendet (7023)'; R = 'Fehlerdetails im Ereignistext suchen.' }
        '7024'  = @{ S = 'MEDIUM'; T = 'Dienst beendet mit service-spezifischem Fehler (7024)'; R = 'Servicefehler-Code nachschlagen.' }
        '7026'  = @{ S = 'MEDIUM'; T = 'Starttreiber konnte nicht geladen werden (7026)'; R = 'Nicht benoetigte Starttreiber entfernen (msconfig/services).' }
        '7031'  = @{ S = 'HIGH';  T = 'Dienst wurde unerwartet beendet (7031)'; R = 'Dienstabstuerze analysieren (7031/7034), Dumps sichern.' }
        '7034'  = @{ S = 'HIGH';  T = 'Dienst wurde unerwartet beendet (7034)'; R = 'Dienstabstuerze analysieren.' }
        '4625'  = @{ S = 'MEDIUM'; T = 'Fehlgeschlagene Anmeldung (4625)'; R = 'Bei haeufigen Fehlversuchen: Brute-Force/Passwortprobleme pruefen.' }
        '4740'  = @{ S = 'MEDIUM'; T = 'Konto gesperrt (4740)'; R = 'Sperrursache (Quell-PC) pruefen, Konto entsperren.' }
        '4771'  = @{ S = 'MEDIUM'; T = 'Kerberos-Vorauthentifizierung fehlgeschlagen (4771)'; R = 'Passwort/Zeitsynchronisation des Clients pruefen.' }
        '4768'  = @{ S = 'INFO';  T = 'Kerberos-TGT-Anforderung (4768)'; R = 'Bei Fehlercodes: Kerberos-Infrastruktur pruefen.' }
        '2213'  = @{ S = 'HIGH';  T = 'DFS-R: Replikation angehalten (2213)'; R = 'DFS-R mit "wmic /namespace:\\root\microsoftdfs path dfsrVolumeConfig where volumeGuid=... call resume" fortsetzen.' }
        '4012'  = @{ S = 'CRITICAL'; T = 'DFS-R: Replikation wegen Offlinezeit angehalten (4012)'; R = 'SYSVOL/DFS-R Initialisierung noetig - keine automatische Reparatur.' }
        '5002'  = @{ S = 'HIGH';  T = 'DFS-R: Verbindungsfehler (5002)'; R = 'RPC/Ports/Firewall zwischen DCs pruefen.' }
        '4'     = @{ S = 'INFO';  T = 'Sicherungsoperation erfolgreich (Backup-Event 4)'; R = 'Backup-Historie dokumentieren.' }
        '20'    = @{ S = 'HIGH';  T = 'Windows Update: Installation fehlgeschlagen (WU 20/43)'; R = 'Fehlercode suchen, WSUS-Erreichbarkeit pruefen, DISM/SFC durchfuehren.' }
        '43'    = @{ S = 'HIGH';  T = 'Windows Update: Installation fehlgeschlagen (43)'; R = 'Update-Fehlercode analysieren.' }
        '1000'  = @{ S = 'MEDIUM'; T = 'Anwendung abgestuerzt (Application Error 1000)'; R = 'Betroffene Anwendung aktualisieren/neu installieren, Dump analysieren.' }
        'Application/1001' = @{ S = 'MEDIUM'; T = 'Fehlerbericht zu Absturz (Application 1001)'; R = 'Zusammenfassung des Fehlerberichts pruefen.' }
        'Application/1000' = @{ S = 'MEDIUM'; T = 'Anwendung abgestuerzt (Application Error 1000)'; R = 'Betroffene Anwendung aktualisieren/neu installieren, Dump analysieren.' }
        '10016' = @{ S = 'LOW';   T = 'DCOM-Berechtigungsfehler (10016)'; R = 'Meist harmlos; nur bei konkreten Funktionsproblemen bereinigen.' }
        '1056'  = @{ S = 'LOW';   T = 'DHCP: Konfigurationsproblem (1056)'; R = 'DHCP-Einstellungen pruefen.' }
        '1796'  = @{ S = 'HIGH';  T = 'LDAP-Signierung wird nicht erzwungen (1796/1797)'; R = 'LDAPServerIntegrity=2 und LdapEnforceChannelBinding konfigurieren.' }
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

    [void]$sb.AppendLine('# Windows-Analyse-Bericht - LuxLens v' + $script:ToolVersion)
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('> Dieser Bericht ist als KI-Eingabe gedacht. Er enthaelt alle gesammelten Befunde,')
    [void]$sb.AppendLine('> Beweise, Rohdaten-Auszuege und Reparaturvorschlaege. Rohdaten liegen im Ordner ``RawExports\``.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('## 1. Systemprofil')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Merkmal | Wert |')
    [void]$sb.AppendLine('|---|---|')
    $c = $script:Ctx
    [void]$sb.AppendLine(('| Hostname | {0} |' -f $c.Hostname))
    [void]$sb.AppendLine(('| Domäne/Arbeitsgruppe | {0} ({1}) |' -f $c.Domain, $c.DomainRoleName))
    [void]$sb.AppendLine(('| Betriebssystem | {0} (Build {1}) |' -f $c.OS, $c.BuildNumber))
    [void]$sb.AppendLine(('| Installiert am | {0} |' -f $c.OSInstallDate))
    [void]$sb.AppendLine(('| Letzter Start | {0} (vor {1} Tagen) |' -f $c.LastBoot.ToString('yyyy-MM-dd HH:mm:ss'), $c.UptimeDays))
    [void]$sb.AppendLine(('| Hardware | {0} {1} |' -f $c.Manufacturer, $c.Model))
    [void]$sb.AppendLine(('| CPU | {0} ({1} Kerne / {2} Threads) |' -f $c.CPU, $c.CPUCores, $c.CPULogical))
    [void]$sb.AppendLine(('| RAM gesamt | {0} GB |' -f $c.TotalRAM_GB))
    [void]$sb.AppendLine(('| Zeitzone | {0} |' -f $c.TimeZone))
    [void]$sb.AppendLine(('| IP-Adressen | {0} |' -f ($c.IPAddresses -join ', ')))
    [void]$sb.AppendLine(('| Administrator-Modus | {0} |' -f $c.IsAdmin))
    [void]$sb.AppendLine(('| PowerShell | {0} |' -f $c.PSVersion))
    [void]$sb.AppendLine(('| Analyse erstellt am | {0} |' -f $c.AnalyzedAt))
    [void]$sb.AppendLine('')

    [void]$sb.AppendLine('## 2. Zusammenfassung')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Schweregrad | Anzahl |')
    [void]$sb.AppendLine('|---|---|')
    foreach ($sev in @('CRITICAL','HIGH','MEDIUM','LOW','INFO','OK','SKIPPED')) {
        $n = 0; if ($bySev.ContainsKey($sev)) { $n = $bySev[$sev] }
        [void]$sb.AppendLine(('| {0} {1} | {2} |' -f (Get-SeverityIcon $sev), $sev, $n))
    }
    [void]$sb.AppendLine('')

    $top = @($sorted | Where-Object { $_.Severity -in @('CRITICAL','HIGH','MEDIUM') })
    [void]$sb.AppendLine('### Prioritaeten (CRITICAL / HIGH / MEDIUM)')
    [void]$sb.AppendLine('')
    if ($top.Count -eq 0) {
        [void]$sb.AppendLine('_Keine kritischen oder auffaelligen Probleme gefunden._')
        [void]$sb.AppendLine('')
    } else {
        [void]$sb.AppendLine('| # | Schweregrad | Kategorie | Titel | Kurz-Empfehlung |')
        [void]$sb.AppendLine('|---|---|---|---|---|')
        $i = 1
        foreach ($f in $top) {
            [void]$sb.AppendLine(('| {0} | {1} {2} | {3} | {4} | {5} |' -f $i, (Get-SeverityIcon $f.Severity), $f.Severity, $f.Category, (Esc $f.Title), (Esc (Trunc $f.Recommendation 160))))
            $i++
        }
        [void]$sb.AppendLine('')
    }

    [void]$sb.AppendLine('## 3. Detailbefunde nach Kategorie')
    [void]$sb.AppendLine('')
    $categories = @($sorted | Select-Object -ExpandProperty Category -Unique | Sort-Object)
    foreach ($cat in $categories) {
        [void]$sb.AppendLine(('### {0}' -f $cat))
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('| ID | Schweregrad | Titel | Details / Beweis | Empfehlung | Fix-Befehle |')
        [void]$sb.AppendLine('|---|---|---|---|---|---|')
        foreach ($f in @($sorted | Where-Object { $_.Category -eq $cat })) {
            $detailText = $f.Detail
            if ($f.Evidence) {
                if ($detailText) { $detailText += '<br/>**Beweis:** ' } else { $detailText = '**Beweis:** ' }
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

    [void]$sb.AppendLine('## 4. Rohdaten-Auszuege (gekuerzt)')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('Vollstaendige Dateien: {0} Dateien im Ordner ``RawExports\`` (siehe Anhang).' -f @($script:RawFiles).Count))
    [void]$sb.AppendLine('')
    $rawToShow = @($script:RawFiles) | Select-Object -First 25
    foreach ($r in $rawToShow) {
        $content = ''
        try { $content = Get-Content -LiteralPath $r.Path -Raw -ErrorAction Stop } catch { }
        if ($content) {
            $preview = $content
            if ($preview.Length -gt 2500) { $preview = $preview.Substring(0, 2500) + "`r`n[... gekuerzt ...]" }
            [void]$sb.AppendLine(('#### {0}' -f ($r.SubDir + '/' + $r.Name).TrimStart('/')))
            [void]$sb.AppendLine('')
            [void]$sb.AppendLine('```')
            [void]$sb.AppendLine($preview.TrimEnd())
            [void]$sb.AppendLine('```')
            [void]$sb.AppendLine('')
        }
    }

    [void]$sb.AppendLine('## 5. Anhang: gesammelte Rohdaten')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Datei | Unterverzeichnis | Groesse (Bytes) |')
    [void]$sb.AppendLine('|---|---|---|')
    foreach ($r in @($script:RawFiles) | Sort-Object SubDir, Name) {
        [void]$sb.AppendLine(('| {0} | {1} | {2} |' -f $r.Name, $r.SubDir, $r.Bytes))
    }
    [void]$sb.AppendLine('')

    [void]$sb.AppendLine('## 6. Pruefliste der durchgefuehrten Checks')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| Pruefung | Kategorie | Dauer (s) |')
    [void]$sb.AppendLine('|---|---|---|')
    foreach ($r in @($script:CheckResults)) {
        [void]$sb.AppendLine(('| {0} | {1} | {2} |' -f $r.Name, $r.Category, $r.Seconds))
    }
    [void]$sb.AppendLine('')

    [void]$sb.AppendLine('## 7. Anweisungen fuer die KI-Analyse')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('```text')
    [void]$sb.AppendLine('Du bist erfahrener Windows-Server-Administrator (AD/Domäne, RDP/RDS, SQL Server, SAP Business One).')
    [void]$sb.AppendLine('Analysiere den obigen Analyse-Bericht eines Windows-Servers:')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('1. Liste ALLE CRITICAL/HIGH/MEDIUM-Probleme nach Dringlichkeit priorisiert auf.')
    [void]$sb.AppendLine('2. Gib zu jedem Problem eine kurze Ursachen-Hypothese basierend auf den Beweisen.')
    [void]$sb.AppendLine('3. Erstelle einen konkreten Reparaturplan mit exakten PowerShell-Befehlen (Schritt fuer Schritt, sicher, reversibel).')
    [void]$sb.AppendLine('4. Erkenne Zusammenhaenge zwischen Befunden (z.B. Zeitabweichung -> Kerberos-Fehler -> RDP-Login fehlgeschlagen).')
    [void]$sb.AppendLine('5. Weise auf fehlende Informationen hin, die fuer die Fehlersuche zusaetzlich benoetigt werden,')
    [void]$sb.AppendLine('   und nenne genau den Befehl/Die Datei, die dafuer benoetigt wird.')
    [void]$sb.AppendLine('6. Antworte auf Deutsch. Formatiere als Tabelle: Prioritaet | Problem | Ursache | Massnahme | Befehl.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('Wenn weitere Rohdaten benoetigt werden: siehe Anhang "Rohdaten" und Ordner RawExports\.')
    [void]$sb.AppendLine('```')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('_Automatisch erstellt von LuxLens v' + $script:ToolVersion + ' am ' + (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '._')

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
    Write-Section 'ZUSAMMENFASSUNG'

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
        Write-Host '   Dringende Punkte:' -ForegroundColor White
        foreach ($f in ($crit | Select-Object -First 12)) {
            Write-Host ("     [{0,-8}] {1}" -f $f.Severity, $f.Title) -ForegroundColor $(if ($f.Severity -eq 'CRITICAL') { 'Red' } else { 'DarkYellow' })
        }
    } else {
        Write-Host ''
        Write-Host '   Keine kritischen oder auffaelligen Probleme gefunden.' -ForegroundColor Green
    }

    Write-Host ''
    Write-Host ('   Bericht : ' + $ReportPath) -ForegroundColor White
    Write-Host ('   JSON    : ' + $JsonPath) -ForegroundColor White
    Write-Host ('   Rohdaten: ' + $script:Ctx.RawDir) -ForegroundColor White
    Write-Host ''
}
