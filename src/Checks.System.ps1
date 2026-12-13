# ============================================================================
#  LuxLens - Checks.System.ps1
#  Betriebssystem, Updates, Ressourcen, Zeit, Rollen, IIS
# ============================================================================

function Test-OsUptime {
    $days = $script:Ctx.UptimeDays
    if ($days -gt 60) {
        Add-Finding -Category 'System' -Id 'SYS-UPTIME-001' -Severity 'MEDIUM' `
            -Title ("System laeuft seit {0} Tagen ohne Neustart" -f $days) `
            -Detail ("Letzter Start: {0}" -f $script:Ctx.LastBoot.ToString('yyyy-MM-dd HH:mm:ss')) `
            -Recommendation 'Laenger laufende Systeme ansammeln Updates, Speicherlecks und Zeitfehler. Wartungsfenster fuer Neustart planen.' | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-UPTIME-001' -Severity 'OK' `
            -Title ("Uptime normal: {0} Tage (Start {1})" -f $days, $script:Ctx.LastBoot.ToString('yyyy-MM-dd HH:mm')) `
            -Detail "Regelmaessige Neustarts sind vorhanden." | Out-Null
    }
}

function Test-PendingReboot {
    $reasons = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
        $reasons += 'Component Based Servicing (CBS) meldet ausstehenden Neustart'
    }
    $pendingRename = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' 'PendingFileRenameOperations'
    if ($pendingRename) { $reasons += 'PendingFileRenameOperations gesetzt (Dateien werden beim Neustart ersetzt)' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
        $reasons += 'Windows Update erfordert Neustart'
    }
    if (Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' 'SetupExecute') {
        $reasons += 'SetupExecute (chkdsk/Setup) ausstehend'
    }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\ServerManager' ) {
        $rm = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\ServerManager' 'RebootPending'
        if ($rm -eq 1) { $reasons += 'ServerManager meldet ausstehenden Neustart' }
    }

    if ($reasons.Count -gt 0) {
        Add-Finding -Category 'System' -Id 'SYS-REBOOT-001' -Severity 'MEDIUM' `
            -Title 'Neustart ausstehend' `
            -Detail ($reasons -join '; ') `
            -Evidence ($reasons -join ' | ') `
            -Recommendation 'Neustart im Wartungsfenster durchfuehren, damit Updates/Rollen sauber aktiv werden.' | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-REBOOT-001' -Severity 'OK' `
            -Title 'Kein ausstehender Neustart' | Out-Null
    }
}

function Test-WindowsUpdate {
    $lastInstall = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\Results\Install' 'LastSuccessTime'
    $lastDetect  = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\Results\Detect' 'LastSuccessTime'
    $wuServer    = Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'WUServer'
    $wuStatusSrv = Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'UseWUServer'

    $evidence = "Letzte Installation: {0} | Letzte Suche: {1}" -f $(if ($lastInstall) { $lastInstall } else { 'unbekannt' }), $(if ($lastDetect) { $lastDetect } else { 'unbekannt' })
    if ($wuServer) { $evidence += " | WSUS: $wuServer" }

    $daysSince = $null
    if ($lastInstall) {
        try {
            $daysSince = [math]::Round(((Get-Date) - [datetime]$lastInstall).TotalDays, 0)
        } catch { }
    }

    if ($null -eq $daysSince) {
        Add-Finding -Category 'System' -Id 'SYS-WU-001' -Severity 'MEDIUM' `
            -Title 'Windows Update: letzte erfolgreiche Installation unbekannt' `
            -Detail $evidence `
            -Recommendation 'Windows Update manuell ausfuehren und Status pruefen (wuauclt /detectnow bzw. UsoClient StartScan).' | Out-Null
    } elseif ($daysSince -gt 45) {
        Add-Finding -Category 'System' -Id 'SYS-WU-001' -Severity 'HIGH' `
            -Title ("Windows Update: seit {0} Tagen keine Installation" -f $daysSince) `
            -Detail $evidence `
            -Recommendation 'Updates pruefen und installieren; bei Fehlern WSUS-Erreichbarkeit und WU-Dienst kontrollieren.' `
            -FixCommands @('Get-WindowsUpdateLog', 'UsoClient StartScan', 'Get-Service wuauserv,bits,cryptsvc | Restart-Service') | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-WU-001' -Severity 'OK' `
            -Title ("Windows Update: letzte Installation vor {0} Tagen" -f $daysSince) `
            -Detail $evidence | Out-Null
    }

    # Ausstehende Updates suchen (kann laenger dauern)
    if (-not $script:CtxQuick) {
        try {
            Write-Log 'Windows Update: suche nach ausstehenden Updates ...' 'INFO'
            $session  = New-Object -ComObject Microsoft.Update.Session
            $searcher = $session.CreateUpdateSearcher()
            $searcher.Online = $false
            $res = $searcher.Search("IsInstalled=0 and Type='Software' and IsHidden=0")
            $count = @($res.Updates).Count
            $titles = @($res.Updates | Select-Object -First 15 | ForEach-Object { $_.Title })
            Save-Raw -Name 'WindowsUpdate_Pending' -Content (($titles -join "`r`n") + "`r`nGesamt: $count") -SubDir 'Commands' | Out-Null
            if ($count -gt 0) {
                Add-Finding -Category 'System' -Id 'SYS-WU-002' -Severity 'MEDIUM' `
                    -Title ("Windows Update: {0} ausstehende Updates" -f $count) `
                    -Detail (($titles -join '; ') | ForEach-Object { Trunc $_ 600 }) `
                    -Recommendation 'Updates im Wartungsfenster installieren (besonders kumulative und .NET-Updates).' | Out-Null
            } else {
                Add-Finding -Category 'System' -Id 'SYS-WU-002' -Severity 'OK' `
                    -Title 'Windows Update: keine ausstehenden Updates' | Out-Null
            }
        } catch {
            Add-Finding -Category 'System' -Id 'SYS-WU-002' -Severity 'SKIPPED' `
                -Title 'Windows Update: Suche nicht moeglich' `
                -Detail $_.Exception.Message | Out-Null
        }
    }
}

function Test-DiskSpace {
    try {
        $allVols = @(Get-Volume -ErrorAction Stop | Where-Object { $_.DriveLetter })
        $vols = @($allVols | Where-Object { $_.DriveType -eq 'Fixed' })
        $other = @($allVols | Where-Object { $_.DriveType -ne 'Fixed' })
        foreach ($o in $other) {
            Add-Finding -Category 'System' -Id ("SYS-DISK-{0}" -f $o.DriveLetter) -Severity 'INFO' `
                -Title ("Laufwerk {0}: {1} (keine Festplatte - Freiplatzpruefung uebersprungen)" -f $o.DriveLetter, $o.DriveType) | Out-Null
        }
    } catch {
        $vols = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" | ForEach-Object {
            [pscustomobject]@{
                DriveLetter = $_.DeviceID -replace ':',''
                FileSystemLabel = $_.VolumeName
                Size = $_.Size
                SizeRemaining = $_.FreeSpace
                FileSystem = $_.FileSystem
                HealthStatus = 'Unknown'
            }
        })
    }
    $lines = @()
    foreach ($v in $vols) {
        $sizeGB = [math]::Round($v.Size / 1GB, 1)
        $freeGB = [math]::Round($v.SizeRemaining / 1GB, 1)
        $freePct = if ($v.Size -gt 0) { [math]::Round(($v.SizeRemaining / $v.Size) * 100, 1) } else { 0 }
        $lines += ("Laufwerk {0}: {1} GB frei von {2} GB ({3} %) - {4} - Health: {5}" -f $v.DriveLetter, $freeGB, $sizeGB, $freePct, $v.FileSystem, $v.HealthStatus)

        if ($freePct -lt 5 -or $freeGB -lt 2) {
            Add-Finding -Category 'System' -Id ("SYS-DISK-{0}" -f $v.DriveLetter) -Severity 'CRITICAL' `
                -Title ("Laufwerk {0}: nur {1} GB frei ({2} %)" -f $v.DriveLetter, $freeGB, $freePct) `
                -Detail ("Gesamtgroesse {0} GB, Dateisystem {1}" -f $sizeGB, $v.FileSystem) `
                -Recommendation 'Speicher sofort freigeben: Windows.old, WinSxS-Komponentenstore (DISM /StartComponentCleanup), TEMP, IIS-Logs, SQL-Backups/Logs, Shadow Copies.' `
                -FixCommands @('Get-ChildItem C:\Windows.old -ErrorAction SilentlyContinue', 'Dism.exe /Online /Cleanup-Image /StartComponentCleanup', 'Get-ChildItem $env:TEMP -Recurse | Measure-Object -Property Length -Sum') | Out-Null
        } elseif ($freePct -lt 15) {
            Add-Finding -Category 'System' -Id ("SYS-DISK-{0}" -f $v.DriveLetter) -Severity 'HIGH' `
                -Title ("Laufwerk {0}: nur {1} GB frei ({2} %)" -f $v.DriveLetter, $freeGB, $freePct) `
                -Recommendation 'Speicher freigeben oder vergrößern, bevor Logs/Backups/DBs das Volume fuellen.' | Out-Null
        } elseif ($freePct -lt 25) {
            Add-Finding -Category 'System' -Id ("SYS-DISK-{0}" -f $v.DriveLetter) -Severity 'LOW' `
                -Title ("Laufwerk {0}: {1} GB frei ({2} %)" -f $v.DriveLetter, $freeGB, $freePct) `
                -Recommendation 'Speicherbeobachtung einrichten (Schwellenwerte/Alerting).' | Out-Null
        } else {
            Add-Finding -Category 'System' -Id ("SYS-DISK-{0}" -f $v.DriveLetter) -Severity 'OK' `
                -Title ("Laufwerk {0}: ausreichend Platz ({1} GB frei, {2} %)" -f $v.DriveLetter, $freeGB, $freePct) | Out-Null
        }
    }
    Save-Raw -Name 'DiskSpace' -Content ($lines -join "`r`n") -SubDir 'Commands' | Out-Null
}

function Test-Pagefile {
    $cs = Get-CimInstance Win32_ComputerSystem
    if ($cs.AutomaticManagedPagefile) {
        Add-Finding -Category 'System' -Id 'SYS-PAGE-001' -Severity 'INFO' `
            -Title 'Auslagerungsdatei wird automatisch verwaltet' `
            -Detail ("RAM gesamt: {0} GB" -f $script:Ctx.TotalRAM_GB) `
            -Recommendation 'Bei SQL-Servern/RDS-Hosts Pagefile manuell dimensionieren (empfohlen: RAM-Größe oder Fixgroesse) und Dump-Faehigkeit sicherstellen.' | Out-Null
    } else {
        $pf = @(Get-CimInstance Win32_PageFileSetting -ErrorAction SilentlyContinue)
        $desc = ($pf | ForEach-Object { "{0} (Init {1} MB / Max {2} MB)" -f $_.Name, $_.InitialSize, $_.MaximumSize }) -join '; '
        $maxMB = ($pf | Measure-Object -Property MaximumSize -Maximum).Maximum
        if ($pf.Count -eq 0) {
            Add-Finding -Category 'System' -Id 'SYS-PAGE-001' -Severity 'HIGH' `
                -Title 'Keine Auslagerungsdatei konfiguriert' `
                -Recommendation 'Ohne Pagefile koennen keine vollstaendigen Speicherabzuege erstellt werden und Anwendungen koennen abstuerzen.' | Out-Null
        } elseif ($maxMB -lt 4096) {
            Add-Finding -Category 'System' -Id 'SYS-PAGE-001' -Severity 'MEDIUM' `
                -Title ("Auslagerungsdatei klein: {0}" -f $desc) `
                -Recommendation 'Fuer Bluescreen-Analysen ist ein Pagefile >= 800 MB (besser System-Managed) noetig.' | Out-Null
        } else {
            Add-Finding -Category 'System' -Id 'SYS-PAGE-001' -Severity 'OK' `
                -Title ("Auslagerungsdatei konfiguriert: {0}" -f $desc) | Out-Null
        }
    }
}

function Test-Memory {
    $os = Get-CimInstance Win32_OperatingSystem
    $freeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
    $totalGB = $script:Ctx.TotalRAM_GB
    $freePct = [math]::Round(($freeGB / $totalGB) * 100, 1)

    $top = @(Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 8 | ForEach-Object {
        "{0} ({1} MB)" -f $_.ProcessName, [math]::Round($_.WorkingSet64 / 1MB, 0)
    })
    Save-Raw -Name 'TopProcesses_Memory' -Content ($top -join "`r`n") -SubDir 'Commands' | Out-Null

    if ($freePct -lt 5) {
        Add-Finding -Category 'System' -Id 'SYS-RAM-001' -Severity 'HIGH' `
            -Title ("Arbeitsspeicher knapp: {0} GB von {1} GB frei ({2} %)" -f $freeGB, $totalGB, $freePct) `
            -Evidence ("Top-Prozesse: {0}" -f ($top -join '; ')) `
            -Recommendation 'Speicherfresser identifizieren, RAM erweitern oder Dienste verteilen. Bei SQL Server MaxServerMemory pruefen.' | Out-Null
    } elseif ($freePct -lt 12) {
        Add-Finding -Category 'System' -Id 'SYS-RAM-001' -Severity 'LOW' `
            -Title ("Arbeitsspeicher moderat ausgelastet: {0} GB frei ({1} %)" -f $freeGB, $freePct) `
            -Evidence ("Top-Prozesse: {0}" -f ($top -join '; ')) `
            -Recommendation 'Auslastung beobachten (RAM-Pressure kann zu SQL/RDS-Problemen fuehren).' | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-RAM-001' -Severity 'OK' `
            -Title ("Arbeitsspeicher OK: {0} GB von {1} GB frei ({2} %)" -f $freeGB, $totalGB, $freePct) | Out-Null
    }
}

function Test-PowerPlan {
    if ($script:Ctx.IsVirtual -and $script:Ctx.DomainRole -lt 4) {
        # nur informativ
    }
    $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/getactivescheme') -TimeoutSec 20
    $scheme = $r.Output.Trim()
    if ($scheme -match '381b4222-f694-41f0-9685-ff5bb260df2e' -or $scheme -match 'Ausbalanciert|Balanced') {
        Add-Finding -Category 'System' -Id 'SYS-POWER-001' -Severity 'LOW' `
            -Title 'Energiesparplan "Ausbalanciert" aktiv' `
            -Detail $scheme `
            -Recommendation 'Fuer Server/RDS/SQL den Hochleistungs-Plan verwenden (CPU-Throttling vermeiden).' `
            -FixCommands @('powercfg.exe /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c') | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-POWER-001' -Severity 'OK' `
            -Title ("Energiesparplan: {0}" -f $scheme) | Out-Null
    }
}

function Test-TimeSync {
    $status = Invoke-Native -FilePath 'w32tm.exe' -Arguments @('/query','/status') -TimeoutSec 20
    $config = Invoke-Native -FilePath 'w32tm.exe' -Arguments @('/query','/configuration') -TimeoutSec 20
    Save-Raw -Name 'TimeSync_Status' -Content ($status.Output + "`r`n--- Konfiguration ---`r`n" + $config.Output) -SubDir 'Commands' | Out-Null

    $src = ''
    if ($config.Output -match '(?m)^\s*Type:\s*(\S+)') { $src = $Matches[1] }
    $lastSync = ''
    if ($status.Output -match '(?m)^\s*Letzte erfolgreiche Synchronisierung.*?:\s*(.+)$') { $lastSync = $Matches[1].Trim() }
    elseif ($status.Output -match '(?m)^\s*Last Successful Sync Time:\s*(.+)$') { $lastSync = $Matches[1].Trim() }

    if ($status.TimedOut -or $status.ExitCode -ne 0) {
        Add-Finding -Category 'System' -Id 'SYS-TIME-001' -Severity 'MEDIUM' `
            -Title 'Zeitsynchronisation: Status nicht abfragbar' `
            -Detail (Trunc $status.Error 300) `
            -Recommendation 'Windows Time-Dienst pruefen: Get-Service W32Time; w32tm /query /status manuell ausfuehren.' | Out-Null
        return
    }

    if ($src -eq 'NoSync') {
        Add-Finding -Category 'System' -Id 'SYS-TIME-001' -Severity 'HIGH' `
            -Title 'Keine Zeitquelle konfiguriert (Type: NoSync)' `
            -Evidence (Trunc $status.Output 400) `
            -Recommendation 'Zeitquelle konfigurieren. Abweichungen > 5 Min. brechen Kerberos/RDP/Anmeldungen.' `
            -FixCommands @('w32tm.exe /config /syncfromflags:domhier /update', 'Restart-Service W32Time', 'w32tm.exe /resync /force') | Out-Null
    } elseif ($src -eq 'NTP' -and $script:Ctx.IsDomainController) {
        Add-Finding -Category 'System' -Id 'SYS-TIME-002' -Severity 'INFO' `
            -Title 'Zeitsynchronisation: externe NTP-Quelle (PDC-Emulator?)' `
            -Evidence ("Type: {0} | Letzte Sync: {1}" -f $src, $lastSync) `
            -Recommendation 'Nur der PDC-Emulator soll NTP (extern) nutzen, alle anderen DC/Clients NT5DS.' | Out-Null
    } elseif ($src -eq 'NT5DS' -and $script:Ctx.IsDomainController -and -not $script:CtxQuick) {
        Add-Finding -Category 'System' -Id 'SYS-TIME-002' -Severity 'INFO' `
            -Title 'Zeitsynchronisation: NT5DS (Domänenhierarchie)' `
            -Evidence ("Letzte Sync: {0}" -f $lastSync) | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-TIME-001' -Severity 'OK' `
            -Title ("Zeitsynchronisation aktiv (Type: {0})" -f $src) `
            -Evidence ("Letzte Sync: {0}" -f $lastSync) | Out-Null
    }

    # Zeitabweichung gegen DC/Quelle pruefen
    if ($script:Ctx.PartOfDomain -and -not $script:CtxQuick) {
        $strip = Invoke-Native -FilePath 'w32tm.exe' -Arguments @('/stripchart','/computer:time.windows.com','/samples:2','/dataonly') -TimeoutSec 25
        if ($strip.Output -match 'error') {
            Add-Finding -Category 'System' -Id 'SYS-TIME-003' -Severity 'LOW' `
                -Title 'Zeitabgleich mit externer Quelle nicht moeglich (nur informativ)' `
                -Detail (Trunc $strip.Output 300) | Out-Null
        }
    }
}

function Test-WindowsActivation {
    try {
        $prod = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND ApplicationId='55c92734-d682-4d71-983e-d6ec3f16059f'" -ErrorAction Stop |
            Where-Object { $_.Name -like '*Windows*' } | Select-Object -First 1
        if (-not $prod) {
            Add-Finding -Category 'System' -Id 'SYS-ACT-001' -Severity 'SKIPPED' -Title 'Windows-Aktivierung: Produktinformation nicht gefunden' | Out-Null
            return
        }
        $statusMap = @{ '0'='Nicht lizenziert'; '1'='Lizenziert'; '2'='OOB-Graezeit'; '3'='OOT (Timebased)'; '4'='Nicht genuine'; '5'='Benachrichtigung'; '6'='Erweiterte Graezeit' }
        $st = [string]$prod.LicenseStatus
        $stName = $statusMap[$st]
        if (-not $stName) { $stName = $st }
        if ($st -eq '1') {
            Add-Finding -Category 'System' -Id 'SYS-ACT-001' -Severity 'OK' `
                -Title ("Windows lizenziert: {0}" -f $prod.Name) `
                -Evidence ("Lizenzstatus: {0}" -f $stName) | Out-Null
        } else {
            Add-Finding -Category 'System' -Id 'SYS-ACT-001' -Severity 'HIGH' `
                -Title ("Windows-Aktivierung: {0}" -f $stName) `
                -Detail ("Edition: {0}" -f $prod.Name) `
                -Recommendation 'Aktivierung pruefen (KMS/MAK), DNS-Eintrag fuer KMS (_vlmcs._tcp) pruefen.' `
                -FixCommands @('cscript.exe //nologo %SystemRoot%\System32\slmgr.vbs /dlv', 'cscript.exe //nologo %SystemRoot%\System32\slmgr.vbs /ato') | Out-Null
        }
    } catch {
        Add-Finding -Category 'System' -Id 'SYS-ACT-001' -Severity 'SKIPPED' -Title 'Windows-Aktivierung konnte nicht geprueft werden' -Detail $_.Exception.Message | Out-Null
    }
}

function Test-RolesAndFeatures {
    if (-not (Get-CommandSafe 'Get-WindowsFeature')) {
        Add-Finding -Category 'System' -Id 'SYS-ROLE-001' -Severity 'SKIPPED' `
            -Title 'Rollen/Features: ServerManager-Modul nicht verfuegbar' `
            -Detail 'Get-WindowsFeature fehlt (kein Server oder RSAT nicht installiert).' | Out-Null
        return
    }
    try {
        $installed = @(Get-WindowsFeature -ErrorAction Stop | Where-Object { $_.InstallState -eq 'Installed' -and $_.FeatureType -in @('Role','Role Service','Feature') })
        $names = $installed | ForEach-Object { $_.Name }
        Save-Raw -Name 'WindowsFeatures_Installed' -Content ($installed | ForEach-Object { "{0} | {1}" -f $_.Name, $_.DisplayName } | Out-String) -SubDir 'Commands' | Out-Null

        Add-Finding -Category 'System' -Id 'SYS-ROLE-001' -Severity 'INFO' `
            -Title ("Installierte Rollen/Features: {0}" -f $installed.Count) `
            -Evidence (Trunc (($installed | Select-Object -ExpandProperty Name) -join ', ') 700) | Out-Null

        $interesting = @{
            'AD-Domain-Services' = 'Active Directory Domain Services'
            'DNS'                = 'DNS-Server'
            'DHCP'               = 'DHCP-Server'
            'RDS-RD-Server'      = 'RDS Sitzungshost'
            'RDS-Connection-Broker' = 'RDS Verbindungsbroker'
            'RDS-Licensing'      = 'RDS Lizenzserver'
            'RDS-Gateway'        = 'RDS Gateway'
            'Web-Server'         = 'IIS'
            'Hyper-V'            = 'Hyper-V'
            'FS-FileServer'      = 'Dateiserver'
            'Print-Server'       = 'Druckserver'
            'UpdateServices'     = 'WSUS'
            'ADRMS'              = 'AD RMS'
        }
        foreach ($k in $interesting.Keys) {
            if ($names -contains $k) {
                Add-Finding -Category 'System' -Id ("SYS-ROLE-{0}" -f $k) -Severity 'INFO' `
                    -Title ("Rolle installiert: {0}" -f $interesting[$k]) | Out-Null
            }
        }
    } catch {
        Add-Finding -Category 'System' -Id 'SYS-ROLE-001' -Severity 'SKIPPED' -Title 'Rollen/Features konnten nicht abgefragt werden' -Detail $_.Exception.Message | Out-Null
    }
}

function Test-DotNet {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full',
        'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v3.5'
    )
    $info = @()
    foreach ($p in $paths) {
        $rel = Get-RegValue $p 'Release'
        $ver = Get-RegValue $p 'Version'
        if ($rel -or $ver) { $info += ("{0} -> Release: {1}, Version: {2}" -f $p, $rel, $ver) }
    }
    if ($info.Count -eq 0) {
        Add-Finding -Category 'System' -Id 'SYS-NET-001' -Severity 'LOW' -Title '.NET Framework nicht gefunden (Registry)' | Out-Null
        return
    }
    $v4 = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' 'Release' 0
    if ($v4 -ge 533320) {
        Add-Finding -Category 'System' -Id 'SYS-NET-001' -Severity 'OK' `
            -Title ("NET Framework installiert (Release {0})" -f $v4) `
            -Evidence ($info -join ' | ') | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-NET-001' -Severity 'LOW' `
            -Title ("NET Framework 4.x alt (Release {0})" -f $v4) `
            -Evidence ($info -join ' | ') `
            -Recommendation 'Aktuelle .NET Framework 4.8.x installieren (Voraussetzung fuer viele Produkte u.a. SAP Business One).' | Out-Null
    }
}

function Test-CrashDumps {
    $memDump = Join-Path $env:SystemRoot 'MEMORY.DMP'
    $miniDir = Join-Path $env:SystemRoot 'Minidump'
    $evidence = @()
    if (Test-Path $memDump) {
        $item = Get-Item $memDump
        $evidence += ("MEMORY.DMP: {0} MB, geaendert {1}" -f [math]::Round($item.Length / 1MB, 1), $item.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))
    }
    $miniCount = 0
    if (Test-Path $miniDir) {
        $minis = @(Get-ChildItem $miniDir -Filter *.dmp -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        $miniCount = $minis.Count
        if ($miniCount -gt 0) {
            $evidence += ("Minidumps: {0}, neuester {1}" -f $miniCount, $minis[0].LastWriteTime.ToString('yyyy-MM-dd HH:mm'))
        }
    }
    $recent = @()
    if (Test-Path $memDump) {
        if ((Get-Item $memDump).LastWriteTime -gt (Get-Date).AddDays(-1 * $script:CtxEventDays)) { $recent += 'MEMORY.DMP' }
    }
    if (Test-Path $miniDir) {
        $recent += @(Get-ChildItem $miniDir -Filter *.dmp -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -gt (Get-Date).AddDays(-1 * $script:CtxEventDays) })
    }

    if ($recent.Count -gt 0) {
        Add-Finding -Category 'System' -Id 'SYS-DUMP-001' -Severity 'HIGH' `
            -Title ("Speicherabzuege vorhanden: {0} Absturz-Dump(s) in den letzten {1} Tagen" -f $recent.Count, $script:CtxEventDays) `
            -Evidence ($evidence -join ' | ') `
            -Recommendation 'Bluescreen/Absturz analysieren (WinDbg: !analyze -v), Treiber und Updates pruefen.' | Out-Null
    } elseif ($evidence.Count -gt 0) {
        Add-Finding -Category 'System' -Id 'SYS-DUMP-001' -Severity 'INFO' `
            -Title 'Aeltere Speicherabzuege vorhanden (keine aktuellen)' `
            -Evidence ($evidence -join ' | ') | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-DUMP-001' -Severity 'OK' `
            -Title 'Keine Absturz-Speicherabzuege vorhanden' | Out-Null
    }
}

function Test-Environment {
    $pathMachine = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' 'Path' ''
    $pathUser = Get-RegValue 'HKCU:\Environment' 'Path' ''
    $pathLen = $pathMachine.Length + $pathUser.Length
    if ($pathLen -gt 2048) {
        Add-Finding -Category 'System' -Id 'SYS-ENV-001' -Severity 'LOW' `
            -Title ("PATH-Umgebungsvariable sehr lang ({0} Zeichen)" -f $pathLen) `
            -Recommendation 'PATH bereinigen - zu lange PATH-Variablen koennen Installationen und Dienste stoeren.' | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-ENV-001' -Severity 'OK' `
            -Title ("PATH-Laenge normal ({0} Zeichen)" -f $pathLen) | Out-Null
    }
    $longPath = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled' 0
    $tempSys = $env:TEMP
    Add-Finding -Category 'System' -Id 'SYS-ENV-002' -Severity 'INFO' `
        -Title ("LongPathsEnabled: {0} | System-Temp: {1}" -f $longPath, $tempSys) | Out-Null
}

function Test-Iis {
    $svc = Get-Service -Name 'W3SVC' -ErrorAction SilentlyContinue
    if (-not $svc) {
        Add-Finding -Category 'System' -Id 'SYS-IIS-001' -Severity 'SKIPPED' `
            -Title 'IIS nicht installiert (W3SVC fehlt) - Webchecks uebersprungen' | Out-Null
        return
    }
    if ($svc.Status -ne 'Running') {
        Add-Finding -Category 'System' -Id 'SYS-IIS-002' -Severity 'HIGH' `
            -Title ("IIS Webdienst (W3SVC) laeuft nicht (Status: {0})" -f $svc.Status) `
            -Recommendation 'Dienst starten und Ursache im Ereignisprotokoll (W3SVC/System) pruefen.' `
            -FixCommands @('Start-Service W3SVC') | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-IIS-002' -Severity 'OK' -Title 'IIS Webdienst (W3SVC) laeuft' | Out-Null
    }

    try {
        if (-not (Get-Module -ListAvailable -Name WebAdministration)) {
            Add-Finding -Category 'System' -Id 'SYS-IIS-003' -Severity 'SKIPPED' -Title 'IIS-Verwaltungsmodule nicht verfuegbar (WebAdministration fehlt)' | Out-Null
            return
        }
        Import-Module WebAdministration -ErrorAction Stop
        $sites = @(Get-Website -ErrorAction Stop)
        $lines = @()
        foreach ($s in $sites) {
            $lines += ("Site: {0} | Status: {1} | Bindings: {2} | Physikalisch: {3}" -f $s.Name, $s.State, (($s.Bindings.Collection | ForEach-Object { $_.Protocol + ' ' + $_.BindingInformation }) -join '; '), $s.PhysicalPath)
            if ($s.State -ne 'Started') {
                Add-Finding -Category 'System' -Id ("SYS-IIS-SITE-{0}" -f ($s.Name -replace '\s','_')) -Severity 'MEDIUM' `
                    -Title ("IIS-Website nicht gestartet: {0}" -f $s.Name) `
                    -Detail ("Status: {0}" -f $s.State) `
                    -Recommendation 'Website starten; Bindings/Ports/Zertifikate pruefen.' `
                    -FixCommands @(("Start-Website -Name '{0}'" -f $s.Name)) | Out-Null
            }
        }
        $pools = @(Get-ChildItem IIS:\AppPools -ErrorAction SilentlyContinue | ForEach-Object {
            $p = $_; $state = (Get-WebAppPoolState -Name $p.Name -ErrorAction SilentlyContinue).Value
            "AppPool: {0} | State: {1} | AutoStart: {2}" -f $p.Name, $state, $p.AutoStart
        })
        $lines += $pools
        foreach ($p in $pools) {
            if ($p -match 'State: Stopped') {
                Add-Finding -Category 'System' -Id 'SYS-IIS-POOL' -Severity 'MEDIUM' `
                    -Title ("IIS-Application Pool gestoppt: {0}" -f ($p -replace '.*AppPool: ','' -replace ' \| State.*','')) `
                    -Recommendation 'AppPool starten und Ereignisprotokoll "Application"/WAS pruefen (oft fehlschlagende Worker-Prozesse).' | Out-Null
            }
        }
        Save-Raw -Name 'IIS_Sites' -Content (($lines | Out-String).Trim()) -SubDir 'Commands' | Out-Null

        # HTTPS-Zertifikate (Ablauf)
        try {
            $bindings = @(Get-WebBinding -Protocol https -ErrorAction SilentlyContinue)
            foreach ($b in $bindings) {
                $hash = $b.CertificateHash
                if ($hash) {
                    $cert = Get-ChildItem Cert:\LocalMachine\My -ErrorAction SilentlyContinue | Where-Object { $_.Thumbprint -eq $hash }
                    if ($cert -and $cert.NotAfter -lt (Get-Date).AddDays(30)) {
                        Add-Finding -Category 'System' -Id 'SYS-IIS-CERT' -Severity 'HIGH' `
                            -Title ("IIS HTTPS-Zertifikat laeuft in {0} Tagen ab: {1}" -f [int]((New-TimeSpan -Start (Get-Date) -End $cert.NotAfter).Days), $cert.Subject) `
                            -Evidence ("Thumbprint: {0} | Gueltig bis: {1}" -f $cert.Thumbprint, $cert.NotAfter.ToString('yyyy-MM-dd')) `
                            -Recommendation 'Zertifikat erneuern und Binding aktualisieren, bevor HTTPS-Verbindungen abgelehnt werden.' | Out-Null
                    }
                }
            }
        } catch { }
    } catch {
        Add-Finding -Category 'System' -Id 'SYS-IIS-003' -Severity 'SKIPPED' -Title 'IIS-Details konnten nicht abgefragt werden' -Detail $_.Exception.Message | Out-Null
    }
}

function Invoke-SystemChecks {
    Invoke-Check -Category 'System' -Name 'Betriebssystem & Uptime' -Script { Test-OsUptime }
    Invoke-Check -Category 'System' -Name 'Ausstehender Neustart' -Script { Test-PendingReboot }
    Invoke-Check -Category 'System' -Name 'Windows Update' -Script { Test-WindowsUpdate }
    Invoke-Check -Category 'System' -Name 'Datentraeger-Freiplatz' -Script { Test-DiskSpace }
    Invoke-Check -Category 'System' -Name 'Auslagerungsdatei' -Script { Test-Pagefile }
    Invoke-Check -Category 'System' -Name 'Arbeitsspeicher' -Script { Test-Memory }
    Invoke-Check -Category 'System' -Name 'Energiesparplan' -Script { Test-PowerPlan }
    Invoke-Check -Category 'System' -Name 'Zeitsynchronisation' -Script { Test-TimeSync }
    Invoke-Check -Category 'System' -Name 'Windows-Aktivierung' -Script { Test-WindowsActivation }
    Invoke-Check -Category 'System' -Name 'Rollen & Features' -Script { Test-RolesAndFeatures }
    Invoke-Check -Category 'System' -Name 'NET Framework' -Script { Test-DotNet }
    Invoke-Check -Category 'System' -Name 'Absturz-Speicherabzuege' -Script { Test-CrashDumps }
    Invoke-Check -Category 'System' -Name 'Umgebung (PATH/Temp)' -Script { Test-Environment }
    Invoke-Check -Category 'System' -Name 'IIS / Webserver' -Script { Test-Iis }
}
