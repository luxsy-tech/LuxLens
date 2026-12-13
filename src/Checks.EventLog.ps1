# ============================================================================
#  LuxLens - Checks.EventLog.ps1
#  Ereignisprotokoll-Auswertung (System, Application, Security, DFS-R, ...)
# ============================================================================

function Test-EventLogHealth {
    param([string]$LogName, [string]$Category, [string]$Prefix)

    $groups = Get-EventGroupSummary -LogName $LogName -Days $script:CtxEventDays -Level @(1, 2) -Top 20
    if (@($groups).Count -eq 0) {
        Add-Finding -Category $Category -Id ($Prefix + '-000') -Severity 'OK' `
            -Title ("{0}: keine Fehler/Warnungen in den letzten {1} Tagen" -f $LogName, $script:CtxEventDays) | Out-Null
        return
    }

    $total = ($groups | Measure-Object -Property Count -Sum).Sum
    $lines = $groups | ForEach-Object {
        "ID {0} | {1}x | {2} | {3} | Letztes: {4} | {5}" -f $_.Id, $_.Count, $_.Level, $_.Provider, $_.LastWritten, $_.SampleMessage
    }
    Save-Raw -Name ("EventLog_{0}" -f $LogName) -Content ($lines -join "`r`n") -SubDir 'EventLogs' | Out-Null

    # Bekannte IDs mit Bewertung
    $worst = 'INFO'
    $rank = @{ 'SKIPPED' = 9; 'OK' = 8; 'INFO' = 7; 'LOW' = 5; 'MEDIUM' = 4; 'HIGH' = 2; 'CRITICAL' = 1 }
    $knownHits = @()
    foreach ($g in $groups) {
        $kb = Get-KnownEventInfo -EventId $g.Id -LogName $LogName
        if ($kb) {
            $knownHits += $kb
            if ($rank[$kb.S] -lt $rank[$worst]) { $worst = $kb.S }
        }
    }

    if ($knownHits.Count -gt 0) {
        $titles = @($knownHits | ForEach-Object { $_['T'] } | Select-Object -Unique) -join ' | '
        Add-Finding -Category $Category -Id ($Prefix + '-KNOWN') -Severity $worst `
            -Title ("{0}: {1} bekannte Problem-Ereignisse" -f $LogName, @($knownHits).Count) `
            -Detail (Trunc $titles 800) `
            -Evidence (Trunc (($groups | ForEach-Object { "ID {0} ({1}x)" -f $_.Id, $_.Count }) -join ', ') 500) `
            -Recommendation (Trunc (@($knownHits | ForEach-Object { $_['R'] } | Select-Object -Unique) -join ' | ') 800) | Out-Null
    }

    # Haeufigste Fehler als Uebersicht
    $topText = ($groups | Select-Object -First 10 | ForEach-Object { "ID {0}: {1}x ({2})" -f $_.Id, $_.Count, $_.Provider }) -join '; '
    $sev = if ($total -gt 200) { 'MEDIUM' } elseif ($total -gt 50) { 'LOW' } else { 'INFO' }
    Add-Finding -Category $Category -Id ($Prefix + '-SUM') -Severity $sev `
        -Title ("{0}: {1} Fehler/Warnungen in {2} Tagen" -f $LogName, $total, $script:CtxEventDays) `
        -Detail (Trunc $topText 900) `
        -Evidence ("Top-Ereignis: ID {0} ({1}x) - {2}" -f $groups[0].Id, $groups[0].Count, (Trunc $groups[0].SampleMessage 250)) `
        -Recommendation 'Details siehe Rohdaten EventLogs\. Haeufige Fehler identifizieren und Ursache beheben.' | Out-Null
}

function Test-ApplicationCrashes {
    $groups = Get-EventGroupSummary -LogName 'Application' -Days $script:CtxEventDays -Level @(1, 2) -IdFilter @(1000, 1001, 1002) -Top 15
    if (@($groups).Count -eq 0) {
        Add-Finding -Category 'EventLog' -Id 'EVT-CRASH-000' -Severity 'OK' `
            -Title 'Keine Anwendungsabstuerze (ID 1000/1001) im Zeitraum' | Out-Null
        return
    }
    $detail = ($groups | ForEach-Object { "ID {0}: {1}x - {2}" -f $_.Id, $_.Count, $_.SampleMessage }) -join "`n"
    Save-Raw -Name 'Application_Crashes' -Content $detail -SubDir 'EventLogs' | Out-Null

    # SAP-spezifische Abstuerze erkennen
    $sapHits = @($groups | Where-Object { $_.SampleMessage -match 'SAP|Business One|B1i|Sbo|DI API|DI Server|ServiceLayer' })
    Add-Finding -Category 'EventLog' -Id 'EVT-CRASH-001' -Severity 'MEDIUM' `
        -Title ("Anwendungsabstuerze: {0} Ereignisgruppen" -f @($groups).Count) `
        -Detail (Trunc $detail 900) `
        -Recommendation 'Betroffene Anwendungen aktualisieren/neu installieren; bei wiederholten Abstuerzen Dumps aus %LOCALAPPDATA%\CrashDumps sichern.' | Out-Null

    if ($sapHits.Count -gt 0) {
        Add-Finding -Category 'EventLog' -Id 'EVT-CRASH-SAP' -Severity 'HIGH' `
            -Title ("SAP-bezogene Anwendungsabstuerze: {0}" -f $sapHits.Count) `
            -Detail (Trunc (($sapHits | ForEach-Object { $_.SampleMessage }) -join ' | ') 800) `
            -Recommendation 'SAP Business One Clients/Add-ons pruefen, Add-on-Kompatibilität mit der B1-Version kontrollieren.' | Out-Null
    }
}

function Test-ServiceCrashEvents {
    $groups = Get-EventGroupSummary -LogName 'System' -Days $script:CtxEventDays -Level @(1, 2) -IdFilter @(7000, 7001, 7009, 7011, 7022, 7023, 7024, 7031, 7034) -Top 15
    if (@($groups).Count -eq 0) {
        Add-Finding -Category 'EventLog' -Id 'EVT-SVC-000' -Severity 'OK' `
            -Title 'Keine Dienststart-/Absturz-Ereignisse (7000-7034) im Zeitraum' | Out-Null
        return
    }
    $detail = ($groups | ForEach-Object { "ID {0}: {1}x - {2}" -f $_.Id, $_.Count, $_.SampleMessage }) -join "`n"
    Save-Raw -Name 'Service_Crash_Events' -Content $detail -SubDir 'EventLogs' | Out-Null
    Add-Finding -Category 'EventLog' -Id 'EVT-SVC-001' -Severity 'HIGH' `
        -Title ("Dienstprobleme im Ereignisprotokoll: {0} Ereignisgruppen" -f @($groups).Count) `
        -Detail (Trunc $detail 900) `
        -Recommendation 'Betroffene Dienste identifizieren (7000=Startfehler, 7031/7034=Absturz), Abhaengigkeiten und Dienstkonto pruefen.' | Out-Null
}

function Test-RebootHistory {
    $groups = Get-EventGroupSummary -LogName 'System' -Days $script:CtxEventDays -Level @(1, 2, 3, 4) -IdFilter @(41, 6005, 6006, 6008, 1001) -Top 10
    if (@($groups).Count -eq 0) {
        Add-Finding -Category 'EventLog' -Id 'EVT-BOOT-000' -Severity 'OK' `
            -Title ("Keine Neustart-/Absturzereignisse in den letzten {0} Tagen" -f $script:CtxEventDays) | Out-Null
        return
    }
    $unexpected = @($groups | Where-Object { $_.Id -in @(41, 6008, 1001) })
    $detail = ($groups | ForEach-Object { "ID {0}: {1}x - Letztes {2}" -f $_.Id, $_.Count, $_.LastWritten }) -join '; '
    Save-Raw -Name 'Boot_History' -Content $detail -SubDir 'EventLogs' | Out-Null

    if ($unexpected.Count -gt 0) {
        Add-Finding -Category 'EventLog' -Id 'EVT-BOOT-001' -Severity 'HIGH' `
            -Title ("Unerwartete Neustarts/Abstuerze: {0} Ereignisgruppen" -f $unexpected.Count) `
            -Detail ("ID 41 = Stromausfall/Reset, 6008 = unerwartetes Herunterfahren, 1001 = BugCheck. {0}" -f $detail) `
            -Recommendation 'Ursache klaeren: Hardware/USV, Treiber, Bluescreen-Dumps analysieren.' | Out-Null
    } else {
        Add-Finding -Category 'EventLog' -Id 'EVT-BOOT-001' -Severity 'INFO' `
            -Title ("Neustarthistorie: {0}" -f $detail) | Out-Null
    }
}

function Test-SecurityLog {
    if (-not (Test-IsAdmin)) {
        Add-Finding -Category 'EventLog' -Id 'EVT-SEC-000' -Severity 'SKIPPED' `
            -Title 'Security-Protokoll nur mit Administratorrechten auswertbar' | Out-Null
        return
    }

    # Fehlgeschlagene Anmeldungen
    $failed = Get-EventGroupSummary -LogName 'Security' -Days $script:CtxEventDays -Level @() -IdFilter @(4625) -Top 5 -MaxEvents 2000
    $failedCount = ($failed | Measure-Object -Property Count -Sum).Sum
    if ($failedCount -gt 50) {
        Add-Finding -Category 'EventLog' -Id 'EVT-SEC-4625' -Severity 'MEDIUM' `
            -Title ("Viele fehlgeschlagene Anmeldungen: {0} (ID 4625)" -f $failedCount) `
            -Detail (Trunc (($failed | ForEach-Object { $_.SampleMessage }) -join ' | ') 700) `
            -Recommendation 'Quell-PC/IP pruefen: vertippte Passwoerter, alte gemappte Laufwerke, Dienste mit altem Passwort oder Brute-Force.' | Out-Null
    } elseif ($failedCount -gt 0) {
        Add-Finding -Category 'EventLog' -Id 'EVT-SEC-4625' -Severity 'INFO' `
            -Title ("Fehlgeschlagene Anmeldungen: {0} (ID 4625)" -f $failedCount) | Out-Null
    }

    # Kontosperrungen
    $lock = Get-EventGroupSummary -LogName 'Security' -Days $script:CtxEventDays -Level @() -IdFilter @(4740) -Top 5 -MaxEvents 500
    $lockCount = ($lock | Measure-Object -Property Count -Sum).Sum
    if ($lockCount -gt 0) {
        Add-Finding -Category 'EventLog' -Id 'EVT-SEC-4740' -Severity 'MEDIUM' `
            -Title ("Kontosperrungen: {0} (ID 4740)" -f $lockCount) `
            -Detail (Trunc (($lock | ForEach-Object { $_.SampleMessage }) -join ' | ') 700) `
            -Recommendation 'Sperrursache im Ereignistext (Quellcomputer) pruefen und dort alte Anmeldedaten/Passwoerter bereinigen.' | Out-Null
    }

    # RDP-Anmeldungen (Typ 10)
    try {
        $rdpEvents = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4624; StartTime = (Get-Date).AddDays(-1 * $script:CtxEventDays) } -MaxEvents 3000 -ErrorAction Stop |
            Where-Object { $_.ToXml() -match '<Data Name="LogonType">10<' })
        Add-Finding -Category 'EventLog' -Id 'EVT-SEC-RDP' -Severity 'INFO' `
            -Title ("Erfolgreiche RDP-Anmeldungen (LogonType 10): {0}" -f $rdpEvents.Count) `
            -Evidence (Trunc (($rdpEvents | Select-Object -First 5 | ForEach-Object { "{0} {1}" -f $_.TimeCreated.ToString('MM-dd HH:mm'), (Trunc $_.Message 120) }) -join ' | ') 600) | Out-Null
    } catch { }

    # Kerberos-Fehler
    $kerb = Get-EventGroupSummary -LogName 'Security' -Days $script:CtxEventDays -Level @() -IdFilter @(4771) -Top 3 -MaxEvents 1000
    $kerbCount = ($kerb | Measure-Object -Property Count -Sum).Sum
    if ($kerbCount -gt 20) {
        Add-Finding -Category 'EventLog' -Id 'EVT-SEC-4771' -Severity 'MEDIUM' `
            -Title ("Kerberos-Vorauthentifizierung fehlgeschlagen: {0}x (ID 4771)" -f $kerbCount) `
            -Detail (Trunc (($kerb | ForEach-Object { $_.SampleMessage }) -join ' | ') 700) `
            -Recommendation 'Meist Passwortwechsel/Zeitabweichung/alte Anmeldedaten. Zeitsynchronisation und betroffene Konten pruefen.' | Out-Null
    }
}

function Test-AdEventLogs {
    $dcLogs = @(
        @{ Log = 'Directory Service'; Prefix = 'EVT-ADDS'; Name = 'Verzeichnisdienst' },
        @{ Log = 'DFS Replication';    Prefix = 'EVT-DFSR'; Name = 'DFS-Replikation (SYSVOL)' },
        @{ Log = 'DNS Server';         Prefix = 'EVT-DNS';  Name = 'DNS-Server' }
    )
    foreach ($l in $dcLogs) {
        $evts = $null
        try {
            $evts = @(Get-WinEvent -FilterHashtable @{ LogName = $l.Log; Level = 1, 2; StartTime = (Get-Date).AddDays(-1 * $script:CtxEventDays) } -MaxEvents 1000 -ErrorAction Stop)
        } catch {
            continue
        }
        if ($evts.Count -eq 0) {
            Add-Finding -Category 'EventLog' -Id ($l.Prefix + '-000') -Severity 'OK' `
                -Title ("{0}: keine Fehler/Warnungen" -f $l.Name) | Out-Null
            continue
        }
        $groups = $evts | Group-Object Id | Sort-Object Count -Descending | Select-Object -First 10
        $detail = ($groups | ForEach-Object {
            $first = $_.Group | Select-Object -First 1
            "ID {0}: {1}x - {2}" -f $_.Name, $_.Count, (Trunc $first.Message 250)
        }) -join "`n"
        Save-Raw -Name ("EventLog_{0}" -f ($l.Log -replace '\s','_')) -Content $detail -SubDir 'EventLogs' | Out-Null

        $sev = 'MEDIUM'
        foreach ($g in $groups) {
            $kb = Get-KnownEventInfo -EventId ([int]$g.Name) -LogName $l.Log
            if ($kb -and $kb.S -in @('CRITICAL','HIGH')) { $sev = $kb.S }
        }
        Add-Finding -Category 'EventLog' -Id ($l.Prefix + '-001') -Severity $sev `
            -Title ("{0}: {1} Fehler/Warnungen" -f $l.Name, $evts.Count) `
            -Detail (Trunc $detail 900) `
            -Recommendation 'Details und Reparaturhinweise siehe Detail; bei DFS-R (4012/2213) besondere Vorsicht - Replikation manuell fortsetzen.' | Out-Null
    }
}

function Test-WindowsPowerShellLog {
    $groups = Get-EventGroupSummary -LogName 'Windows PowerShell' -Days $script:CtxEventDays -Level @(1, 2) -Top 5
    if (@($groups).Count -gt 0) {
        $detail = ($groups | ForEach-Object { "ID {0}: {1}x - {2}" -f $_.Id, $_.Count, $_.SampleMessage }) -join "`n"
        Add-Finding -Category 'EventLog' -Id 'EVT-PS-001' -Severity 'LOW' `
            -Title ("PowerShell-Protokoll: {0} Fehler/Warnungen" -f (($groups | Measure-Object -Property Count -Sum).Sum)) `
            -Detail (Trunc $detail 700) `
            -Recommendation 'Fehlschlagende Skripte/Aufgaben identifizieren (oft geplante Aufgaben mit Fehlern).' | Out-Null
    }
}

function Invoke-EventLogChecks {
    Invoke-Check -Category 'EventLog' -Name 'Ereignisprotokoll System' -Script { Test-EventLogHealth -LogName 'System' -Category 'EventLog' -Prefix 'EVT-SYS' }
    Invoke-Check -Category 'EventLog' -Name 'Ereignisprotokoll Application' -Script { Test-EventLogHealth -LogName 'Application' -Category 'EventLog' -Prefix 'EVT-APP' }
    Invoke-Check -Category 'EventLog' -Name 'Neustart-/Absturzhistorie' -Script { Test-RebootHistory }
    Invoke-Check -Category 'EventLog' -Name 'Anwendungsabstuerze' -Script { Test-ApplicationCrashes }
    Invoke-Check -Category 'EventLog' -Name 'Dienst-Ereignisse' -Script { Test-ServiceCrashEvents }
    Invoke-Check -Category 'EventLog' -Name 'Security-Protokoll' -Script { Test-SecurityLog }
    Invoke-Check -Category 'EventLog' -Name 'AD/DNS/DFS-R Ereignisprotokolle' -Script { Test-AdEventLogs }
    Invoke-Check -Category 'EventLog' -Name 'PowerShell-Protokoll' -Script { Test-WindowsPowerShellLog }
}
