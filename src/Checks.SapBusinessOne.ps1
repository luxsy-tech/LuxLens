# ============================================================================
#  LuxLens - Checks.SapBusinessOne.ps1
#  SAP Business One: Dienste, Service Layer, License Server, B1i, Logs
# ============================================================================

function Get-SapEnvironment {
    $env = [pscustomobject]@{
        Detected     = $false
        Services     = @()
        InstallPaths = @()
        Products     = @()
        LogRoots     = @()
        IsHana       = $false
    }

    # Dienste suchen
    try {
        $svcs = @(Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object {
            $_.Name -match 'SAP|B1i|BusinessOne|Business_One' -or $_.DisplayName -match 'SAP|Business One|B1i' -or $_.PathName -match 'SAP Business One|B1i|Service Layer'
        })
        $env.Services = $svcs | ForEach-Object {
            [pscustomobject]@{ Name = $_.Name; DisplayName = $_.DisplayName; State = $_.State; StartMode = $_.StartMode; PathName = $_.PathName }
        }
        if ($env.Services.Count -gt 0) { $env.Detected = $true }
    } catch { }

    # Installationspfade via Registry (Deinstallationsliste)
    $uninstallKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($k in $uninstallKeys) {
        try {
            $items = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue | Where-Object {
                $_.DisplayName -match 'SAP Business One|Business One|B1i|Integration Framework|Service Layer|License Server|DI API|DI Server|SAP HANA'
            }
            foreach ($i in $items) {
                $env.Products += [pscustomobject]@{ Name = $i.DisplayName; Version = $i.DisplayVersion; Location = $i.InstallLocation }
                if ($i.InstallLocation) { $env.InstallPaths += $i.InstallLocation }
            }
        } catch { }
    }
    if ($env.Products.Count -gt 0) { $env.Detected = $true }

    # Typische Verzeichnisse
    $candidates = @()
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, 'C:\', 'D:\', 'E:\')) {
        if (-not $base) { continue }
        $sapRoot = Join-Path $base 'SAP'
        if (Test-Path -LiteralPath $sapRoot) { $candidates += $sapRoot }
        $b1Root = Join-Path $base 'Program Files (x86)\SAP'
        if (Test-Path -LiteralPath $b1Root) { $candidates += $b1Root }
    }
    foreach ($p in @('C:\Program Files (x86)\SAP', 'C:\Program Files\SAP', 'C:\ProgramData\SAP')) {
        if (Test-Path -LiteralPath $p) { $candidates += $p }
    }
    $env.InstallPaths = @($env.InstallPaths + $candidates | Where-Object { $_ } | Select-Object -Unique)

    foreach ($p in $env.InstallPaths) {
        try {
            $sub = @(Get-ChildItem -LiteralPath $p -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'Business One|B1i|Service Layer|License|DI API|DI Server|HANA|Integration' })
            if ($sub.Count -gt 0) {
                $env.Detected = $true
                $env.LogRoots += $sub.FullName
            }
        } catch { }
    }
    $env.LogRoots = @($env.LogRoots | Select-Object -Unique)

    # HANA?
    $env.IsHana = [bool](Get-Service -Name 'hdbdaemon' -ErrorAction SilentlyContinue)
    if ($env.IsHana) { $env.Detected = $true }

    $script:SapEnv = $env
    $script:CtxSapDetected = $env.Detected
    return $env
}

function Test-SapServices {
    $e = $script:SapEnv
    if (-not $e -or $e.Services.Count -eq 0) {
        Add-Finding -Category 'SAP' -Id 'SAP-SVC-000' -Severity 'SKIPPED' `
            -Title 'Keine SAP-Dienste gefunden' | Out-Null
        return
    }
    $lines = @()
    foreach ($s in $e.Services) {
        $lines += ("{0} | {1} | State: {2} | StartMode: {3} | {4}" -f $s.Name, $s.DisplayName, $s.State, $s.StartMode, $s.PathName)
        if ($s.State -ne 'Running' -and $s.StartMode -ne 'Disabled') {
            Add-Finding -Category 'SAP' -Id ("SAP-SVC-{0}" -f ($s.Name -replace '\W','_')) -Severity 'HIGH' `
                -Title ("SAP-Dienst laeuft nicht: {0} ({1})" -f $s.DisplayName, $s.Name) `
                -Detail ("State: {0} | StartMode: {1} | Pfad: {2}" -f $s.State, $s.StartMode, $s.PathName) `
                -Recommendation 'SAP-Dienst starten und zugehoeriges Log auf Fehler pruefen. License Server/Service Layer/B1i benoetigt fuer SAP Business One.' `
                -FixCommands @(("Start-Service -Name '{0}'" -f $s.Name)) | Out-Null
        } elseif ($s.State -eq 'Running') {
            Add-Finding -Category 'SAP' -Id ("SAP-SVC-{0}" -f ($s.Name -replace '\W','_')) -Severity 'OK' `
                -Title ("SAP-Dienst laeuft: {0}" -f $s.DisplayName) | Out-Null
        }
    }
    Save-Raw -Name 'SAP_Services' -Content ($lines -join "`r`n") -SubDir 'SAP' | Out-Null
}

function Test-SapProducts {
    $e = $script:SapEnv
    if (-not $e -or $e.Products.Count -eq 0) {
        Add-Finding -Category 'SAP' -Id 'SAP-PROD-000' -Severity 'INFO' `
            -Title 'Keine SAP-Produkte in der Deinstallationsliste gefunden' `
            -Detail ("Gefundene SAP-Verzeichnisse: {0}" -f (($e.InstallPaths | Select-Object -First 5) -join ', ')) | Out-Null
        return
    }
    $detail = ($e.Products | ForEach-Object { "{0} {1} ({2})" -f $_.Name, $_.Version, $_.Location }) -join ' | '
    Save-Raw -Name 'SAP_Products' -Content $detail -SubDir 'SAP' | Out-Null
    Add-Finding -Category 'SAP' -Id 'SAP-PROD-001' -Severity 'INFO' `
        -Title ("Installierte SAP-Produkte: {0}" -f $e.Products.Count) `
        -Evidence (Trunc $detail 800) | Out-Null

    # Versionen vergleichen (alte Versionen erkennen)
    $old = @($e.Products | Where-Object { $_.Version -match '^9\.[0-2]' -or $_.Version -match '^8\.' })
    if ($old.Count -gt 0) {
        Add-Finding -Category 'SAP' -Id 'SAP-PROD-002' -Severity 'MEDIUM' `
            -Title ("Alte SAP Business One Version(en) installiert: {0}" -f (($old | ForEach-Object { $_.Name + ' ' + $_.Version }) -join ', ')) `
            -Recommendation 'SAP Business One auf eine aktuelle Version/Plattform aktualisieren (Support-Ende beachten).' | Out-Null
    }
}

function Test-SapPorts {
    $knownPorts = @{40000 = 'SAP B1 Service Layer (HTTPS)'; 40001 = 'SAP B1 Service Layer Admin'; 8080 = 'B1i Integration Framework (HTTP)'; 8443 = 'B1i (HTTPS)'; 30000 = 'SAP License/Message Server?'; 30015 = 'SAP HANA (indexserver)'; 2575 = 'SAP LDAPS?'; 8983 = 'SAP B1i?'}
    try {
        $listeners = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue)
    } catch {
        $listeners = @()
    }
    if ($listeners.Count -eq 0) {
        Add-Finding -Category 'SAP' -Id 'SAP-PORT-000' -Severity 'SKIPPED' -Title 'Port-Abfrage nicht moeglich' | Out-Null
        return
    }

    $procMap = @{}
    foreach ($l in $listeners) {
        $procName = ''
        try { $procName = (Get-Process -Id $l.OwningProcess -ErrorAction SilentlyContinue).ProcessName } catch { }
        $procMap[$l.LocalPort] = $procName
    }

    $sapListeners = @()
    foreach ($p in ($listeners | Select-Object -ExpandProperty LocalPort -Unique)) {
        $procName = $procMap[$p]
        $isSapPort = $knownPorts.ContainsKey([int]$p)
        $isSapProc = ($procName -match 'B1i|ServiceLayer|LicenseServer|SAP|hdb|sqlservr|java')
        if ($isSapPort -or $isSapProc) {
            $sapListeners += "Port {0} | Prozess: {1} | {2}" -f $p, $procName, $knownPorts[[int]$p]
        }
    }
    Save-Raw -Name 'SAP_Ports' -Content (($sapListeners | Sort-Object) -join "`r`n") -SubDir 'SAP' | Out-Null

    if ($sapListeners.Count -gt 0) {
        Add-Finding -Category 'SAP' -Id 'SAP-PORT-001' -Severity 'INFO' `
            -Title ("SAP-bezogene Lauschports: {0}" -f $sapListeners.Count) `
            -Evidence (Trunc (($sapListeners | Sort-Object) -join ' | ') 700) | Out-Null
    }

    # Service Layer Pruefung (falls installiert)
    $slSvc = $script:SapEnv.Services | Where-Object { $_.Name -match 'ServiceLayer|Service Layer' -or $_.DisplayName -match 'Service Layer' } | Select-Object -First 1
    if ($slSvc) {
        if ($slSvc.State -eq 'Running') {
            $ok = $false
            foreach ($port in @(40000, 40001)) {
                if ($listeners | Where-Object { $_.LocalPort -eq $port }) { $ok = $true }
            }
            if ($ok) {
                Add-Finding -Category 'SAP' -Id 'SAP-SL-001' -Severity 'OK' `
                    -Title 'SAP Business One Service Layer laeuft und lauscht' `
                    -Evidence (Trunc (($sapListeners | Where-Object { $_ -match '40000|40001' }) -join ' | ') 400) | Out-Null
            } else {
                Add-Finding -Category 'SAP' -Id 'SAP-SL-001' -Severity 'MEDIUM' `
                    -Title 'Service Layer-Dienst laeuft, aber kein Listener auf Port 40000/40001' `
                    -Recommendation 'Service-Layer-Log pruefen (Startfehler, Zertifikat, Portkonflikt) und Dienst neu starten.' | Out-Null
            }
        }
    }

    # B1i Pruefung
    $b1iSvc = $script:SapEnv.Services | Where-Object { $_.Name -match 'B1i' -or $_.DisplayName -match 'B1i|Integration Framework' } | Select-Object -First 1
    if ($b1iSvc -and $b1iSvc.State -eq 'Running') {
        $b1iListen = @($listeners | Where-Object { $_.LocalPort -in @(8080, 8443, 8983) })
        if ($b1iListen.Count -eq 0) {
            Add-Finding -Category 'SAP' -Id 'SAP-B1I-001' -Severity 'MEDIUM' `
                -Title 'B1i Integration Framework laeuft, aber erwartete Ports (8080/8443) nicht offen' `
                -Recommendation 'B1i-Konfiguration (server.xml/Ports) und Logs pruefen.' | Out-Null
        } else {
            Add-Finding -Category 'SAP' -Id 'SAP-B1I-001' -Severity 'OK' `
                -Title ("B1i laeuft (Ports: {0})" -f (($b1iListen | ForEach-Object { $_.LocalPort }) -join ', ')) | Out-Null
        }
    }
}

function Test-SapLogs {
    $e = $script:SapEnv
    if (-not $e -or $e.LogRoots.Count -eq 0) {
        Add-Finding -Category 'SAP' -Id 'SAP-LOG-000' -Severity 'SKIPPED' `
            -Title 'Keine SAP-Verzeichnisse fuer Log-Suche gefunden' | Out-Null
        return
    }

    $cutoff = (Get-Date).AddDays(-1 * $script:CtxLogDays)
    $logFiles = @()
    foreach ($root in $e.LogRoots) {
        try {
            $logFiles += @(Get-ChildItem -LiteralPath $root -Recurse -File -Depth 6 -Include *.log, *.txt, *.trc, *.dmp -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -gt $cutoff -and $_.Length -gt 0 -and $_.Length -lt 300MB })
        } catch { }
    }
    $logFiles = @($logFiles | Sort-Object LastWriteTime -Descending | Select-Object -First 120)

    if ($logFiles.Count -eq 0) {
        Add-Finding -Category 'SAP' -Id 'SAP-LOG-001' -Severity 'INFO' `
            -Title ("Keine aktuellen SAP-Logdateien (letzte {0} Tage) gefunden" -f $script:CtxLogDays) `
            -Evidence ("Durchsuchte Pfade: {0}" -f (($e.LogRoots | Select-Object -First 6) -join '; ')) | Out-Null
        return
    }

    $errorPattern = '(?i)\b(ERROR|FATAL|SEVERE|Exception|CRASH|Access is denied|OutOfMemory|Connection refused|failed|timeout|corrupt)\b'
    $totalErrors = 0
    $perFile = @()
    $samples = @()

    foreach ($f in $logFiles) {
        try {
            $tail = Get-Content -LiteralPath $f.FullName -Tail 400 -ErrorAction Stop
        } catch { continue }
        $errs = @($tail | Where-Object { $_ -match $errorPattern })
        if ($errs.Count -gt 0) {
            $totalErrors += $errs.Count
            $perFile += ("{0}: {1} Fehlerzeilen" -f $f.FullName, $errs.Count)
            $samples += @($errs | Select-Object -Last 3 | ForEach-Object { "[$($f.Name)] " + (Trunc $_ 220) })
        }
    }

    # Rohdaten: Ausschnitte der fehlerreichsten Dateien
    $topFiles = @($logFiles | Select-Object -First 12)
    foreach ($f in $topFiles) {
        try {
            $tail = Get-Content -LiteralPath $f.FullName -Tail 80 -ErrorAction Stop
            Save-Raw -Name ("SAPLog_" + $f.Name) -Content ("Datei: {0}`r`nLetzte Aenderung: {1}`r`n---`r`n{2}" -f $f.FullName, $f.LastWriteTime, ($tail -join "`r`n")) -SubDir 'SAP\Logs' | Out-Null
        } catch { }
    }
    if ($perFile.Count -gt 0) {
        Save-Raw -Name 'SAP_Log_ErrorSummary' -Content (($perFile | Select-Object -First 30) -join "`r`n") -SubDir 'SAP' | Out-Null
    }

    $allLogs = ($logFiles | ForEach-Object { "{0} | {1} | {2} MB | {3}" -f $_.FullName, $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm'), [math]::Round($_.Length / 1MB, 2), $_.Extension }) -join "`r`n"
    Save-Raw -Name 'SAP_Log_FileList' -Content $allLogs -SubDir 'SAP' | Out-Null

    if ($totalErrors -gt 50) {
        Add-Finding -Category 'SAP' -Id 'SAP-LOG-002' -Severity 'HIGH' `
            -Title ("SAP-Logs: {0} Fehlerzeilen in {1} Logdateien (letzte {2} Tage)" -f $totalErrors, $logFiles.Count, $script:CtxLogDays) `
            -Evidence (Trunc (($samples | Select-Object -First 8) -join ' | ') 900) `
            -Recommendation 'SAP-Logs im Detail analysieren (Rohdaten SAP\Logs\). Haeufig: Lizenzfehler, DB-Verbindungsfehler, Zertifikatsprobleme, Speicher.' | Out-Null
    } elseif ($totalErrors -gt 0) {
        Add-Finding -Category 'SAP' -Id 'SAP-LOG-002' -Severity 'MEDIUM' `
            -Title ("SAP-Logs: {0} Fehlerzeilen in {1} Logdateien" -f $totalErrors, $logFiles.Count) `
            -Evidence (Trunc (($samples | Select-Object -First 6) -join ' | ') 900) `
            -Recommendation 'Auffaellige Eintraege pruefen (Rohdaten SAP\Logs\).' | Out-Null
    } else {
        Add-Finding -Category 'SAP' -Id 'SAP-LOG-002' -Severity 'OK' `
            -Title ("SAP-Logs ohne Fehlerzeilen ({0} Logdateien geprueft)" -f $logFiles.Count) | Out-Null
    }

    # Spezifische Muster
    $patterns = @(
        @{ Pat = '(?i)license.*(invalid|expired|not found|error)'; Sev = 'HIGH'; Title = 'SAP-Lizenzfehler in Logs'; Rec = 'Lizenzserver/SLD pruefen, Lizenzen erneuern/aktivieren (License Manager).' },
        @{ Pat = '(?i)(login failed|authentication failed|not authorized)'; Sev = 'MEDIUM'; Title = 'Anmeldefehler in SAP-Logs'; Rec = 'DB-Logins/DI-Server-Benutzer und Passwoerter pruefen.' },
        @{ Pat = '(?i)(connection.*(refused|reset|timeout)|cannot connect)'; Sev = 'MEDIUM'; Title = 'Verbindungsfehler in SAP-Logs'; Rec = 'Netzwerk, Datenbank-Erreichbarkeit, Ports und Dienste pruefen.' },
        @{ Pat = '(?i)outofmemory|OutOfMemoryError'; Sev = 'HIGH'; Title = 'Speicherfehler (OutOfMemory) in SAP-Logs'; Rec = 'Java-Heap/Speicher des B1i/Service Layer erhoehen, RAM pruefen.' },
        @{ Pat = '(?i)(certificate|ssl|tls).*(expired|invalid|error)'; Sev = 'HIGH'; Title = 'Zertifikats-/TLS-Fehler in SAP-Logs'; Rec = 'Zertifikate erneuern (Service Layer/B1i HTTPS) und Gueltigkeit pruefen.' }
    )
    $allErrText = ($samples | Select-Object -First 400) -join "`n"
    foreach ($p in $patterns) {
        if ($allErrText -match $p.Pat) {
            Add-Finding -Category 'SAP' -Id ("SAP-LOGP-{0}" -f ($p.Pat -replace '\W','_').Substring(0, 12)) -Severity $p.Sev `
                -Title $p.Title `
                -Evidence (Trunc ($allErrText | Select-String -Pattern $p.Pat -AllMatches | Select-Object -First 3) 600) `
                -Recommendation $p.Rec | Out-Null
        }
    }
}

function Test-SapEventLogs {
    # Windows-Ereignisprotokolle mit SAP-Bezug
    $sapLogs = @(Get-WinEvent -ListLog * -ErrorAction SilentlyContinue | Where-Object { $_.LogName -match 'SAP|BusinessOne|B1i' })
    foreach ($l in $sapLogs) {
        try {
            $evts = @(Get-WinEvent -FilterHashtable @{ LogName = $l.LogName; Level = 1, 2; StartTime = (Get-Date).AddDays(-1 * $script:CtxEventDays) } -MaxEvents 200 -ErrorAction Stop)
            if ($evts.Count -gt 0) {
                $detail = ($evts | Select-Object -First 10 | ForEach-Object { "ID {0} ({1}): {2}" -f $_.Id, $_.TimeCreated.ToString('MM-dd HH:mm'), (Trunc $_.Message 250) }) -join "`n"
                Save-Raw -Name ("SAP_EVT_" + ($l.LogName -replace '\W','_')) -Content $detail -SubDir 'SAP' | Out-Null
                Add-Finding -Category 'SAP' -Id ("SAP-EVT-{0}" -f ($l.LogName -replace '\W','_')) -Severity 'MEDIUM' `
                    -Title ("SAP-Ereignisprotokoll '{0}': {1} Fehler/Warnungen" -f $l.LogName, $evts.Count) `
                    -Detail (Trunc $detail 800) `
                    -Recommendation 'Ereignisse analysieren und mit SAP-Logdateien abgleichen.' | Out-Null
            }
        } catch { }
    }

    # Prozesse
    $sapProcs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'B1i|ServiceLayer|LicenseServer|SAP|Sbo|DI.?API|hdb|jstart' })
    if ($sapProcs.Count -gt 0) {
        $desc = ($sapProcs | ForEach-Object { "{0} (PID {1}, {2} MB)" -f $_.ProcessName, $_.Id, [math]::Round($_.WorkingSet64 / 1MB, 0) }) -join '; '
        Save-Raw -Name 'SAP_Processes' -Content $desc -SubDir 'SAP' | Out-Null
        Add-Finding -Category 'SAP' -Id 'SAP-PROC-001' -Severity 'INFO' `
            -Title ("SAP-Prozesse aktiv: {0}" -f $sapProcs.Count) `
            -Evidence (Trunc $desc 700) | Out-Null
    }
}

function Test-SapDiskSpace {
    $e = $script:SapEnv
    if (-not $e -or $e.InstallPaths.Count -eq 0) { return }
    $drives = @()
    foreach ($p in $e.InstallPaths) {
        try {
            $root = Split-Path -Path $p -Qualifier
            if ($root) { $drives += $root }
        } catch { }
    }
    $drives = @($drives | Select-Object -Unique)
    foreach ($d in $drives) {
        try {
            $vol = Get-PSDrive -Name ($d -replace ':','') -ErrorAction Stop
            $freeGB = [math]::Round($vol.Free / 1GB, 1)
            $usedGB = [math]::Round(($vol.Used + $vol.Free) / 1GB, 1)
            if ($freeGB -lt 10) {
                Add-Finding -Category 'SAP' -Id ("SAP-DISK-{0}" -f ($d -replace ':','')) -Severity 'HIGH' `
                    -Title ("SAP-Laufwerk {0}: nur {1} GB frei" -f $d, $freeGB) `
                    -Recommendation 'Platz freigeben - SAP-Logs, Transaktionsprotokolle und Backups fuellen sonst das Laufwerk.' | Out-Null
            } else {
                Add-Finding -Category 'SAP' -Id ("SAP-DISK-{0}" -f ($d -replace ':','')) -Severity 'OK' `
                    -Title ("SAP-Laufwerk {0}: {1} GB frei von {2} GB" -f $d, $freeGB, $usedGB) | Out-Null
            }
        } catch { }
    }
}

function Invoke-SapChecks {
    Invoke-Check -Category 'SAP' -Name 'SAP-Umgebung erkennen' -Script {
        $e = Get-SapEnvironment
        if (-not $e.Detected) {
            Add-Finding -Category 'SAP' -Id 'SAP-DETECT' -Severity 'SKIPPED' `
                -Title 'Keine SAP-Installation erkannt - SAP-Checks uebersprungen' `
                -Detail ("Geprueft: Dienste, Registry, Verzeichnisse unter {0}" -f (($e.InstallPaths | Select-Object -First 5) -join ', ')) | Out-Null
        } else {
            Add-Finding -Category 'SAP' -Id 'SAP-DETECT' -Severity 'INFO' `
                -Title 'SAP-Installation erkannt' `
                -Evidence ("Pfade: {0} | Dienste: {1}" -f (($e.InstallPaths | Select-Object -First 5) -join '; '), (($e.Services | ForEach-Object { $_.Name }) -join ', ')) | Out-Null
        }
    }
    if ($script:CtxSapDetected) {
        Invoke-Check -Category 'SAP' -Name 'SAP-Produkte & Versionen' -Script { Test-SapProducts }
        Invoke-Check -Category 'SAP' -Name 'SAP-Dienste' -Script { Test-SapServices }
        Invoke-Check -Category 'SAP' -Name 'SAP-Ports (Service Layer/B1i)' -Script { Test-SapPorts }
        Invoke-Check -Category 'SAP' -Name 'SAP-Logdateien analysieren' -Script { Test-SapLogs }
        Invoke-Check -Category 'SAP' -Name 'SAP-Ereignisprotokolle & Prozesse' -Script { Test-SapEventLogs }
        Invoke-Check -Category 'SAP' -Name 'SAP-Laufwerksplatz' -Script { Test-SapDiskSpace }
    }
}
