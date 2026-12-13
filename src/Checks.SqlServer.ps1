# ============================================================================
#  LuxLens - Checks.SqlServer.ps1
#  SQL-Server-Instanzen, Konfiguration, Datenbanken, Backups, Fehlerprotokolle
# ============================================================================

function Get-SqlInstances {
    $instances = @()
    $key = 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\SQL'
    try {
        if (Test-Path $key) {
            $props = Get-ItemProperty -LiteralPath $key -ErrorAction Stop
            foreach ($p in $props.PSObject.Properties) {
                if ($p.Name -notin @('PSPath','PSParentPath','PSChildName','PSDrive','PSProvider')) {
                    $instances += [pscustomobject]@{ Name = $p.Name; RegId = $p.Value }
                }
            }
        }
    } catch { }
    return $instances
}

function Get-SqlConnectionString {
    param([string]$InstanceName)
    if ($InstanceName -eq 'MSSQLSERVER') { return '(local)' }
    return ("{0}\{1}" -f $env:COMPUTERNAME, $InstanceName)
}

function Invoke-SqlQuery {
    param([string]$InstanceName, [string]$Query, [int]$TimeoutSec = 60)
    if (-not (Get-CommandSafe 'sqlcmd.exe')) { return $null }
    $server = Get-SqlConnectionString -InstanceName $InstanceName
    $r = Invoke-Native -FilePath 'sqlcmd.exe' -Arguments @('-S', $server, '-E', '-W', '-h', '-1', '-s', '|', '-b', '-Q', "`"$Query`"") -TimeoutSec $TimeoutSec
    if ($r.ExitCode -ne 0) {
        return [pscustomobject]@{ Ok = $false; Data = @(); Error = ($r.Output + ' ' + $r.Error) }
    }
    $rows = @($r.Output -split "`r?`n" | Where-Object { $_ -match '\S' -and $_ -notmatch '^\(\d+ rows?\)' } | ForEach-Object { $_.Trim() })
    return [pscustomobject]@{ Ok = $true; Data = $rows; Error = '' }
}

function Test-SqlInstanceBasics {
    $instances = Get-SqlInstances
    if ($instances.Count -eq 0) {
        Add-Finding -Category 'SQLServer' -Id 'SQL-000' -Severity 'SKIPPED' `
            -Title 'Keine SQL-Server-Instanzen gefunden (Registry leer)' `
            -Detail 'Microsoft SQL Server ist nicht installiert (oder wurde unter anderem Namen installiert).' | Out-Null
        return
    }
    $script:SqlInstances = $instances

    foreach ($inst in $instances) {
        $name = $inst.Name
        $regId = $inst.RegId
        $setupKey = "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\$regId\Setup"

        $version = Get-RegValue $setupKey 'Version' ''
        $edition = Get-RegValue $setupKey 'Edition' ''
        $patch   = Get-RegValue $setupKey 'PatchLevel' ''
        $dataRoot = Get-RegValue $setupKey 'SQLDataRoot' ''

        Add-Finding -Category 'SQLServer' -Id ("SQL-INST-{0}" -f ($name -replace '\W','_')) -Severity 'INFO' `
            -Title ("SQL-Server-Instanz gefunden: {0}" -f $name) `
            -Evidence ("Version: {0} | Edition: {1} | Patchlevel: {2} | Pfad: {3}" -f $version, $edition, $patch, $dataRoot) | Out-Null

        # Dienste
        $svcName = if ($name -eq 'MSSQLSERVER') { 'MSSQLSERVER' } else { ('MSSQL$' + $name) }
        $agentName = if ($name -eq 'MSSQLSERVER') { 'SQLSERVERAGENT' } else { ('SQLAgent$' + $name) }
        $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -ne 'Running') {
            Add-Finding -Category 'SQLServer' -Id ("SQL-SVC-{0}" -f ($name -replace '\W','_')) -Severity 'CRITICAL' `
                -Title ("SQL-Server-Dienst laeuft NICHT: {0} (Instanz {1})" -f $svcName, $name) `
                -Detail ("Status: {0} | Starttyp: {1}" -f $svc.Status, $svc.StartType) `
                -Recommendation 'SQL-Dienst starten und Fehlerprotokoll pruefen. SAP Business One/Anwendungen koennen ohne DB nicht arbeiten.' `
                -FixCommands @(("Start-Service -Name '{0}'" -f $svcName)) | Out-Null
        } elseif ($svc) {
            Add-Finding -Category 'SQLServer' -Id ("SQL-SVC-{0}" -f ($name -replace '\W','_')) -Severity 'OK' `
                -Title ("SQL-Server-Dienst laeuft: {0}" -f $svcName) `
                -Evidence ("Starttyp: {0}" -f $svc.StartType) | Out-Null
        }

        $agent = Get-Service -Name $agentName -ErrorAction SilentlyContinue
        if ($agent) {
            if ($agent.Status -ne 'Running') {
                Add-Finding -Category 'SQLServer' -Id ("SQL-AGENT-{0}" -f ($name -replace '\W','_')) -Severity 'MEDIUM' `
                    -Title ("SQL Server Agent gestoppt: {0}" -f $agentName) `
                    -Recommendation 'SQL Agent starten, wenn Wartungsplaene/Backups ueber Jobs laufen.' `
                    -FixCommands @(("Start-Service -Name '{0}'" -f $agentName)) | Out-Null
            } else {
                Add-Finding -Category 'SQLServer' -Id ("SQL-AGENT-{0}" -f ($name -replace '\W','_')) -Severity 'OK' `
                    -Title ("SQL Server Agent laeuft: {0}" -f $agentName) | Out-Null
            }
        }

        # TCP/IP-Konfiguration
        $tcpKey = "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\$regId\MSSQLServer\SuperSocketNetLib\Tcp"
        $tcpEnabled = Get-RegValue $tcpKey 'Enabled' 0
        $ipAllKey = "$tcpKey\IPAll"
        $tcpPort = Get-RegValue $ipAllKey 'TcpPort' ''
        $dynPort = Get-RegValue $ipAllKey 'TcpDynamicPorts' ''
        $portText = if ($tcpPort) { $tcpPort } elseif ($dynPort) { "dynamisch ($dynPort)" } else { 'unbekannt' }

        if ($tcpEnabled -ne 1) {
            Add-Finding -Category 'SQLServer' -Id ("SQL-TCP-{0}" -f ($name -replace '\W','_')) -Severity 'HIGH' `
                -Title ("SQL-Server TCP/IP deaktiviert (Instanz {0})" -f $name) `
                -Recommendation 'TCP/IP in der SQL Server-Konfiguration aktivieren, sonst sind nur lokale/Shared-Memory-Verbindungen moeglich.' | Out-Null
        } else {
            Add-Finding -Category 'SQLServer' -Id ("SQL-TCP-{0}" -f ($name -replace '\W','_')) -Severity 'OK' `
                -Title ("SQL-Server TCP/IP aktiv (Port {0}, Instanz {1})" -f $portText, $name) | Out-Null
            if ($dynPort -and -not $tcpPort) {
                Add-Finding -Category 'SQLServer' -Id ("SQL-TCPDYN-{0}" -f ($name -replace '\W','_')) -Severity 'MEDIUM' `
                    -Title ("Instanz {0} nutzt dynamische Ports" -f $name) `
                    -Detail ("TcpDynamicPorts = {0}" -f $dynPort) `
                    -Recommendation 'Festen Port konfigurieren - dynamische Ports aendern sich nach Neustart und brechen Verbindungen.' | Out-Null
            }
        }
    }

    # SQL Browser bei benannten Instanzen
    $named = @($instances | Where-Object { $_.Name -ne 'MSSQLSERVER' })
    if ($named.Count -gt 0) {
        $browser = Get-Service -Name 'SQLBrowser' -ErrorAction SilentlyContinue
        if ($browser -and $browser.Status -ne 'Running') {
            Add-Finding -Category 'SQLServer' -Id 'SQL-BROWSER' -Severity 'MEDIUM' `
                -Title 'SQL Browser-Dienst laeuft nicht (benannte Instanzen!)' `
                -Recommendation 'SQL Browser starten, damit Clients benannte Instanzen aufloesen koennen.' `
                -FixCommands @('Start-Service SQLBrowser') | Out-Null
        }
    }
}

function Test-SqlErrorLog {
    foreach ($inst in $script:SqlInstances) {
        $setupKey = "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\$($inst.RegId)\Setup"
        $dataRoot = Get-RegValue $setupKey 'SQLDataRoot' ''
        if (-not $dataRoot) { continue }

        $logDir = Join-Path $dataRoot 'MSSQL\Log'
        $errLog = Join-Path $logDir 'ERRORLOG'
        if (-not (Test-Path -LiteralPath $errLog)) {
            Add-Finding -Category 'SQLServer' -Id ("SQL-LOG-{0}" -f ($inst.Name -replace '\W','_')) -Severity 'SKIPPED' `
                -Title ("SQL-Fehlerprotokoll nicht gefunden: {0}" -f $errLog) | Out-Null
            continue
        }

        try {
            $lines = Get-Content -LiteralPath $errLog -Tail 3000 -ErrorAction Stop
        } catch {
            Add-Finding -Category 'SQLServer' -Id ("SQL-LOG-{0}" -f ($inst.Name -replace '\W','_')) -Severity 'LOW' `
                -Title 'SQL-Fehlerprotokoll nicht lesbar' -Detail $_.Exception.Message | Out-Null
            continue
        }

        $errors = @($lines | Where-Object { $_ -match 'Error:\s*\d+|Severity:\s*(1[6-9]|2[0-5])|failure|failed|deadlock|corrupt' })
        $recent = @($errors | Select-Object -Last 25)
        Save-Raw -Name ("SQL_ErrorLog_{0}" -f $inst.Name) -Content (($lines | Select-Object -Last 150) -join "`r`n") -SubDir 'SQL' | Out-Null

        # Spezifische Muster
        $patterns = @(
            @{ Pat = 'Error: 8(23|24|25)'; Sev = 'CRITICAL'; Title = 'SQL-Datenbank-Beschädigung/Korruptionsfehler (823/824/825)'; Rec = 'Datenbank sofort pruefen (DBCC CHECKDB), Backups validieren.' },
            @{ Pat = 'Error: 701';       Sev = 'HIGH';     Title = 'SQL Server: nicht genug Arbeitsspeicher (701)'; Rec = 'MaxServerMemory/Verfuegbarkeit pruefen.' },
            @{ Pat = 'Error: 1101';      Sev = 'HIGH';     Title = 'SQL Server: kein Speicher fuer Datenbankseiten (1101)'; Rec = 'TempDB/Speicherauslastung pruefen.' },
            @{ Pat = 'Error: 1105';      Sev = 'HIGH';     Title = 'SQL Server: keine Platz fuer Transaktionsprotokoll (1105)'; Rec = 'Platz freigeben, Log-Dateien sichern/verkleinern.' },
            @{ Pat = 'Error: 9002';      Sev = 'HIGH';     Title = 'Transaktionsprotokoll voll (9002)'; Rec = 'Log-Backup durchfuehren, Recovery-Model/Platz pruefen.' },
            @{ Pat = 'Error: 18456';     Sev = 'MEDIUM';   Title = 'SQL-Anmeldung fehlgeschlagen (18456)'; Rec = 'Login-Problem: Benutzername/Passwort/Rechte/Authentication Mode.' },
            @{ Pat = 'Error: 833';       Sev = 'MEDIUM';   Title = 'Lange E/A-Operation (833)'; Rec = 'Storage-Performance/Latenzen pruefen.' },
            @{ Pat = 'Error: 17182';     Sev = 'MEDIUM';   Title = 'SQL Server Startup/Konfigurationsproblem (17182)'; Rec = 'Startparameter und Fehlerprotokoll pruefen.' },
            @{ Pat = 'deadlock';         Sev = 'LOW';      Title = 'Deadlocks im SQL-Fehlerprotokoll'; Rec = 'Deadlock-Trace (1222) aktivieren, betroffene Abfragen optimieren.' }
        )
        foreach ($p in $patterns) {
            $hits = @($errors | Where-Object { $_ -match $p.Pat })
            if ($hits.Count -gt 0) {
                Add-Finding -Category 'SQLServer' -Id ("SQL-LOGP-{0}" -f (($inst.Name + $p.Pat) -replace '\W','_')) -Severity $p.Sev `
                    -Title ("Instanz {0}: {1} ({2} Treffer)" -f $inst.Name, $p.Title, $hits.Count) `
                    -Evidence (Trunc (($hits | Select-Object -Last 3) -join ' | ') 800) `
                    -Recommendation $p.Rec | Out-Null
            }
        }

        if ($errors.Count -eq 0) {
            Add-Finding -Category 'SQLServer' -Id ("SQL-LOG-{0}" -f ($inst.Name -replace '\W','_')) -Severity 'OK' `
                -Title ("SQL-Fehlerprotokoll von {0}: keine Fehler in den letzten Eintraegen" -f $inst.Name) | Out-Null
        } else {
            Add-Finding -Category 'SQLServer' -Id ("SQL-LOG-{0}" -f ($inst.Name -replace '\W','_')) -Severity 'MEDIUM' `
                -Title ("SQL-Fehlerprotokoll von {0}: {1} fehlerartige Zeilen" -f $inst.Name, $errors.Count) `
                -Evidence (Trunc (($recent | Select-Object -First 5) -join ' | ') 800) `
                -Recommendation 'Fehlerprotokoll im Detail pruefen (Rohdaten SQL\SQL_ErrorLog_*.txt).' | Out-Null
        }
    }
}

function Test-SqlDatabases {
    if (-not (Get-CommandSafe 'sqlcmd.exe')) {
        Add-Finding -Category 'SQLServer' -Id 'SQL-DB-000' -Severity 'SKIPPED' `
            -Title 'sqlcmd.exe nicht installiert - DB-Details konnten nicht abgefragt werden' `
            -Detail 'Installieren Sie "SQL Server Command Line Utilities" oder fuehren Sie die Abfragen im SSMS aus.' | Out-Null
        return
    }

    foreach ($inst in $script:SqlInstances) {
        $iName = $inst.Name
        $tag = $iName -replace '\W', '_'

        # Verbindungstest
        $conn = Invoke-SqlQuery -InstanceName $iName -Query "SELECT @@VERSION" -TimeoutSec 45
        if (-not $conn -or -not $conn.Ok) {
            Add-Finding -Category 'SQLServer' -Id ("SQL-CONN-{0}" -f $tag) -Severity 'MEDIUM' `
                -Title ("Keine Verbindung zur SQL-Instanz {0} via sqlcmd" -f $iName) `
                -Evidence (Trunc $conn.Error 500) `
                -Recommendation 'Pruefen: Dienst laeuft, TCP/IP aktiv, Windows-Authentifizierung/Berechtigungen (sysadmin oder public + VIEW SERVER STATE).' | Out-Null
            continue
        }
        $versionLine = ($conn.Data | Select-Object -First 1)
        Add-Finding -Category 'SQLServer' -Id ("SQL-CONN-{0}" -f $tag) -Severity 'OK' `
            -Title ("SQL-Verbindung OK: {0}" -f $iName) `
            -Evidence (Trunc $versionLine 400) | Out-Null

        # Datenbankzustand
        $dbRes = Invoke-SqlQuery -InstanceName $iName -Query "SET NOCOUNT ON; SELECT name + '|' + state_desc + '|' + recovery_model_desc + '|' + CAST(compatibility_level AS varchar) FROM sys.databases"
        if ($dbRes.Ok) {
            $bad = @($dbRes.Data | Where-Object { $_ -notmatch '\|ONLINE\|' })
            Save-Raw -Name ("SQL_Databases_{0}" -f $iName) -Content ($dbRes.Data -join "`r`n") -SubDir 'SQL' | Out-Null
            if ($bad.Count -gt 0) {
                Add-Finding -Category 'SQLServer' -Id ("SQL-DBSTATE-{0}" -f $tag) -Severity 'CRITICAL' `
                    -Title ("Instanz {0}: {1} Datenbank(en) nicht ONLINE" -f $iName, $bad.Count) `
                    -Evidence (Trunc ($bad -join ' | ') 700) `
                    -Recommendation 'Datenbanken wiederherstellen/online setzen: ALTER DATABASE <Name> SET ONLINE; Zustand (RECOVERY_PENDING, SUSPECT, OFFLINE) pruefen.' `
                    -FixCommands @('SELECT name, state_desc, user_access_desc FROM sys.databases WHERE state_desc <> ''ONLINE''') | Out-Null
            } else {
                Add-Finding -Category 'SQLServer' -Id ("SQL-DBSTATE-{0}" -f $tag) -Severity 'OK' `
                    -Title ("Instanz {0}: alle {1} Datenbanken ONLINE" -f $iName, @($dbRes.Data).Count) | Out-Null
            }

            $simple = @($dbRes.Data | Where-Object { $_ -match '\|SIMPLE\|' })
            if ($simple.Count -gt 0 -and $script:CtxSapDetected) {
                Add-Finding -Category 'SQLServer' -Id ("SQL-DBREC-{0}" -f $tag) -Severity 'LOW' `
                    -Title ("Instanz {0}: {1} Datenbank(en) im SIMPLE-Recovery-Modus" -f $iName, $simple.Count) `
                    -Evidence (Trunc ($simple -join ', ') 500) `
                    -Recommendation 'Fuer produktive Daten (SAP Business One) FULL-Recovery + regelmaessige Log-Backups verwenden.' | Out-Null
            }
        }

        # Letzte Backups
        $bkRes = Invoke-SqlQuery -InstanceName $iName -Query "SET NOCOUNT ON; SELECT d.name + '|' + ISNULL(CONVERT(varchar(19), MAX(b.backup_finish_date), 120), 'NIE') FROM sys.databases d LEFT JOIN msdb.dbo.backupset b ON b.database_name = d.name AND b.type IN ('D','I') WHERE d.name NOT IN ('tempdb') GROUP BY d.name"
        if ($bkRes.Ok -and $bkRes.Data.Count -gt 0) {
            Save-Raw -Name ("SQL_Backups_{0}" -f $iName) -Content ($bkRes.Data -join "`r`n") -SubDir 'SQL' | Out-Null
            $never = @($bkRes.Data | Where-Object { $_ -match '\|NIE$' })
            $old = @()
            foreach ($row in $bkRes.Data) {
                if ($row -match '\|(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})$') {
                    try {
                        $age = ((Get-Date) - [datetime]$Matches[1]).TotalDays
                        if ($age -gt 7) { $old += "$row ($([math]::Round($age,0)) Tage)" }
                    } catch { }
                }
            }
            if ($never.Count -gt 0) {
                Add-Finding -Category 'SQLServer' -Id ("SQL-BACKUP-{0}" -f $tag) -Severity 'HIGH' `
                    -Title ("Instanz {0}: {1} Datenbank(en) OHNE jemals ein Vollbackup" -f $iName, $never.Count) `
                    -Evidence (Trunc ($never -join ', ') 700) `
                    -Recommendation 'Backup-Strategie einrichten (SQL Agent Jobs/Wartungsplan) und Backups regelmaessig testen.' | Out-Null
            } elseif ($old.Count -gt 0) {
                Add-Finding -Category 'SQLServer' -Id ("SQL-BACKUP-{0}" -f $tag) -Severity 'MEDIUM' `
                    -Title ("Instanz {0}: veraltete Backups ({1} Datenbank(en) > 7 Tage)" -f $iName, $old.Count) `
                    -Evidence (Trunc ($old -join ' | ') 700) `
                    -Recommendation 'Backup-Haeufigkeit pruefen; ohne aktuelles Backup ist kein Point-in-Time-Recovery moeglich.' | Out-Null
            } else {
                Add-Finding -Category 'SQLServer' -Id ("SQL-BACKUP-{0}" -f $tag) -Severity 'OK' `
                    -Title ("Instanz {0}: Backups aktuell" -f $iName) `
                    -Evidence (Trunc (($bkRes.Data | Select-Object -First 6) -join ' | ') 500) | Out-Null
            }
        }

        # Speicherkonfiguration
        $memRes = Invoke-SqlQuery -InstanceName $iName -Query "SET NOCOUNT ON; SELECT name + '|' + CAST(value_in_use AS varchar) FROM sys.configurations WHERE name IN ('max server memory (MB)','min server memory (MB)','max degree of parallelism','optimize for ad hoc workloads')"
        if ($memRes.Ok) {
            Save-Raw -Name ("SQL_Memory_{0}" -f $iName) -Content ($memRes.Data -join "`r`n") -SubDir 'SQL' | Out-Null
            $maxMem = ($memRes.Data | Where-Object { $_ -match '^max server memory' })
            if ($maxMem -and $maxMem -match '\|(2147483647|\d{9,})$') {
                Add-Finding -Category 'SQLServer' -Id ("SQL-MEM-{0}" -f $tag) -Severity 'MEDIUM' `
                    -Title ("Instanz {0}: MaxServerMemory nicht begrenzt ({1})" -f $iName, $maxMem) `
                    -Recommendation ('MaxServerMemory begrenzen (empfohlen ca. 70-80 % des RAMs bei dediziertem SQL-Server, sonst Druck auf OS/RDS). Server hat {0} GB RAM.' -f $script:Ctx.TotalRAM_GB) `
                    -FixCommands @(("EXEC sp_configure 'show advanced options', 1; RECONFIGURE; EXEC sp_configure 'max server memory', 12288; RECONFIGURE; -- Wert in MB anpassen")) | Out-Null
            } else {
                Add-Finding -Category 'SQLServer' -Id ("SQL-MEM-{0}" -f $tag) -Severity 'OK' `
                    -Title ("Instanz {0}: Speicherkonfiguration gesetzt" -f $iName) `
                    -Evidence (Trunc ($memRes.Data -join ' | ') 400) | Out-Null
            }
        }

        # Fehlgeschlagene SQL-Agent-Jobs
        $jobRes = Invoke-SqlQuery -InstanceName $iName -Query "SET NOCOUNT ON; SELECT TOP 15 j.name + '|' + CONVERT(varchar(8), h.run_date) + '|' + ISNULL(LEFT(h.message, 200), '') FROM msdb.dbo.sysjobhistory h JOIN msdb.dbo.sysjobs j ON j.job_id = h.job_id WHERE h.run_status = 0 AND h.step_id = 0 ORDER BY h.run_date DESC, h.run_time DESC"
        if ($jobRes.Ok -and $jobRes.Data.Count -gt 0) {
            Save-Raw -Name ("SQL_FailedJobs_{0}" -f $iName) -Content ($jobRes.Data -join "`r`n") -SubDir 'SQL' | Out-Null
            Add-Finding -Category 'SQLServer' -Id ("SQL-JOBS-{0}" -f $tag) -Severity 'MEDIUM' `
                -Title ("Instanz {0}: fehlgeschlagene SQL-Agent-Jobs" -f $iName) `
                -Evidence (Trunc (($jobRes.Data | Select-Object -First 5) -join ' | ') 800) `
                -Recommendation 'Jobs (oft Backups/Wartungsplaene) pruefen und Fehlerursache beheben.' | Out-Null
        }

        # Dateigroessen/Platz
        $fileRes = Invoke-SqlQuery -InstanceName $iName -Query "SET NOCOUNT ON; SELECT DB_NAME(database_id) + '|' + type_desc + '|' + name + '|' + CAST(size*8/1024 AS varchar) + '|' + CAST(CAST(growth AS int) AS varchar) FROM sys.master_files ORDER BY DB_NAME(database_id), type_desc"
        if ($fileRes.Ok -and $fileRes.Data.Count -gt 0) {
            Save-Raw -Name ("SQL_Files_{0}" -f $iName) -Content ($fileRes.Data -join "`r`n") -SubDir 'SQL' | Out-Null
            $logRows = @($fileRes.Data | Where-Object { $_ -match '\|LOG\|' })
            $bigLogs = @($logRows | Where-Object {
                if ($_ -match '\|(\d+)\|') { [int]$Matches[1] -gt 10240 } else { $false }
            })
            if ($bigLogs.Count -gt 0) {
                Add-Finding -Category 'SQLServer' -Id ("SQL-LOGSIZE-{0}" -f $tag) -Severity 'LOW' `
                    -Title ("Instanz {0}: grosse Transaktionsprotokolle (>10 GB)" -f $iName) `
                    -Evidence (Trunc ($bigLogs -join ' | ') 600) `
                    -Recommendation 'Log-Backups haeufiger durchfuehren und Recovery-Model pruefen - grosse Logs fuellen das Volume.' | Out-Null
            }
        }
    }
}

function Test-SqlSecurityBasics {
    foreach ($inst in $script:SqlInstances) {
        $regId = $inst.RegId
        $loginMode = Get-RegValue "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\$regId\MSSQLServer" 'LoginMode' 0
        $modeName = if ($loginMode -eq 2) { 'Gemischt (Windows + SQL-Authentifizierung)' } else { 'Nur Windows-Authentifizierung' }
        $sev = if ($loginMode -eq 2) { 'LOW' } else { 'OK' }
        Add-Finding -Category 'SQLServer' -Id ("SQL-SEC-{0}" -f ($inst.Name -replace '\W','_')) -Severity $sev `
            -Title ("Instanz {0}: Authentifizierungsmodus = {1}" -f $inst.Name, $modeName) `
            -Recommendation 'Windows-Authentifizierung bevorzugen; SA-Konto deaktivieren/starke Kennwoerter erzwingen.' | Out-Null
    }
}

function Invoke-SqlChecks {
    $script:SqlInstances = @()
    Invoke-Check -Category 'SQLServer' -Name 'SQL-Instanzen & Dienste' -Script { Test-SqlInstanceBasics }
    if (@($script:SqlInstances).Count -gt 0) {
        Invoke-Check -Category 'SQLServer' -Name 'SQL-Fehlerprotokolle' -Script { Test-SqlErrorLog }
        Invoke-Check -Category 'SQLServer' -Name 'SQL-Datenbanken & Backups' -Script { Test-SqlDatabases }
        Invoke-Check -Category 'SQLServer' -Name 'SQL-Sicherheitsgrundlagen' -Script { Test-SqlSecurityBasics }
    }
}
