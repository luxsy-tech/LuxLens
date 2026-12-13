# ============================================================================
#  LuxLens - Checks.Storage.ps1
#  Volumes, Datentraeger-Gesundheit, NTFS, VSS, Backup, BitLocker
# ============================================================================

function Test-VolumeHealth {
    try {
        $vols = @(Get-Volume -ErrorAction Stop | Where-Object { $_.DriveLetter })
    } catch {
        Add-Finding -Category 'Storage' -Id 'STO-VOL-000' -Severity 'SKIPPED' -Title 'Volume-Abfrage nicht moeglich (Storage-Modul fehlt)' | Out-Null
        return
    }
    foreach ($v in $vols) {
        if ($v.HealthStatus -ne 'Healthy') {
            Add-Finding -Category 'Storage' -Id ("STO-VOL-{0}" -f $v.DriveLetter) -Severity 'CRITICAL' `
                -Title ("Volume {0}: HealthStatus = {1}" -f $v.DriveLetter, $v.HealthStatus) `
                -Recommendation 'Datentraeger pruefen, Daten sichern, ggf. Volume/Datentraeger ersetzen.' | Out-Null
        }
        if ($v.FileSystem -and $v.FileSystem -ne 'NTFS' -and $v.FileSystem -ne 'ReFS') {
            Add-Finding -Category 'Storage' -Id ("STO-FS-{0}" -f $v.DriveLetter) -Severity 'LOW' `
                -Title ("Volume {0}: ungewoehnliches Dateisystem {1}" -f $v.DriveLetter, $v.FileSystem) | Out-Null
        }
    }
    Add-Finding -Category 'Storage' -Id 'STO-VOL-001' -Severity 'OK' `
        -Title ("Volumes geprueft: {0} (alle mit Laufwerksbuchstaben)" -f $vols.Count) | Out-Null
}

function Test-DiskHealth {
    try {
        $disks = @(Get-Disk -ErrorAction Stop)
        $rows = @()
        foreach ($d in $disks) {
            $rows += ("Disk {0} ({1}) | OperationalStatus: {2} | HealthStatus: {3} | Size: {4} GB | Bus: {5}" -f `
                $d.Number, $d.FriendlyName, ($d.OperationalStatus -join ','), $d.HealthStatus, [math]::Round($d.Size / 1GB, 0), $d.BusType)
            if ($d.HealthStatus -ne 'Healthy' -or $d.OperationalStatus -notcontains 'Online') {
                Add-Finding -Category 'Storage' -Id ("STO-DISK-{0}" -f $d.Number) -Severity 'CRITICAL' `
                    -Title ("Datentraeger {0} ({1}) nicht gesund: {2}" -f $d.Number, $d.FriendlyName, $d.HealthStatus) `
                    -Evidence ($rows -join ' | ') `
                    -Recommendation 'SOFORT Daten sichern, Datentraeger pruefen/ersetzen. Pruefen ob RAID/Datentraegerfehler vorliegen.' | Out-Null
            }
        }
        Save-Raw -Name 'Disks' -Content ($rows -join "`r`n") -SubDir 'Commands' | Out-Null

        # PhysicalDisk (SMART)
        if (Get-CommandSafe 'Get-PhysicalDisk') {
            $pd = @(Get-PhysicalDisk -ErrorAction SilentlyContinue)
            $pdRows = @($pd | ForEach-Object { "PD {0} ({1}) | Health: {2} | MediaType: {3} | Size: {4} GB" -f $_.DeviceId, $_.FriendlyName, $_.HealthStatus, $_.MediaType, [math]::Round($_.Size / 1GB, 0) })
            Save-Raw -Name 'PhysicalDisks' -Content ($pdRows -join "`r`n") -SubDir 'Commands' | Out-Null
            $bad = @($pd | Where-Object { $_.HealthStatus -ne 'Healthy' })
            if ($bad.Count -gt 0) {
                Add-Finding -Category 'Storage' -Id 'STO-PD-001' -Severity 'CRITICAL' `
                    -Title ("Physical Disks mit Fehlerstatus: {0}" -f $bad.Count) `
                    -Evidence (Trunc ($pdRows -join ' | ') 600) `
                    -Recommendation 'Datentraeger ersetzen (SMART meldet Fehler), Backups verifizieren.' | Out-Null
            } else {
                Add-Finding -Category 'Storage' -Id 'STO-PD-001' -Severity 'OK' `
                    -Title ("Physical Disks gesund: {0}" -f $pd.Count) | Out-Null
            }
        }
    } catch {
        Add-Finding -Category 'Storage' -Id 'STO-DISK-000' -Severity 'SKIPPED' -Title 'Datentraeger-Abfrage nicht moeglich' -Detail $_.Exception.Message | Out-Null
    }
}

function Test-NtfsDirty {
    $drives = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" | ForEach-Object { $_.DeviceID })
    $clean = @()
    foreach ($d in $drives) {
        $r = Invoke-Native -FilePath 'fsutil.exe' -Arguments @('dirty','query', $d) -TimeoutSec 20
        $t = $r.Output
        $isDirty = ($t -match 'is dirty') -or ($t -match 'ist fehlerhaft' -and $t -notmatch 'NICHT fehlerhaft')
        if ($isDirty) {
            Add-Finding -Category 'Storage' -Id ("STO-NTFS-{0}" -f ($d -replace ':','')) -Severity 'HIGH' `
                -Title ("Volume {0}: NTFS Dirty-Bit gesetzt (unkontrollierter Abbruch)" -f $d) `
                -Detail $t.Trim() `
                -Recommendation 'Beim naechsten Start fuehrt Windows chkdsk aus. Vorher Backup, dann Neustart planen.' `
                -FixCommands @(("chkdsk.exe {0} /f" -f $d)) | Out-Null
        } else {
            $clean += $d
        }
    }
    if ($clean.Count -gt 0) {
        Add-Finding -Category 'Storage' -Id 'STO-NTFS-000' -Severity 'OK' `
            -Title ("NTFS-Zustand sauber (kein Dirty-Bit): {0}" -f ($clean -join ', ')) | Out-Null
    }
}

function Test-ShadowCopies {
    $r = Invoke-Native -FilePath 'vssadmin.exe' -Arguments @('list','shadows') -TimeoutSec 60
    Save-Raw -Name 'VSS_Shadows' -Content $r.Output -SubDir 'Commands' | Out-Null
    $count = ([regex]::Matches($r.Output, 'Schattenkopie Auflistung|Shadow Copy Set ID')).Count
    if ($count -eq 0) {
        Add-Finding -Category 'Storage' -Id 'STO-VSS-001' -Severity 'LOW' `
            -Title 'Keine Schattenkopien (VSS) vorhanden' `
            -Recommendation 'Fruehere Versionen einrichten oder Sicherungssoftware verwenden - Schattenkopien ermoeglichen File-Level-Restore.' | Out-Null
    } else {
        $dates = @([regex]::Matches($r.Output, '\d{2}\.\d{2}\.\d{4} \d{2}:\d{2}:\d{2}') | ForEach-Object { $_.Value })
        $newest = ($dates | Sort-Object -Descending | Select-Object -First 1)
        Add-Finding -Category 'Storage' -Id 'STO-VSS-001' -Severity 'INFO' `
            -Title ("Schattenkopien vorhanden: {0} Eintraege (neueste: {1})" -f $count, $newest) | Out-Null
    }

    # VSS Writer Status
    $w = Invoke-Native -FilePath 'vssadmin.exe' -Arguments @('list','writers') -TimeoutSec 60
    Save-Raw -Name 'VSS_Writers' -Content $w.Output -SubDir 'Commands' | Out-Null
    if ($w.Output -match 'Fehler|Error') {
        $badWriters = @()
        foreach ($block in ($w.Output -split "`r`n`r`n")) {
            if ($block -match 'Fehler|Error' -and $block -match 'Name:"([^"]+)"') {
                $badWriters += $Matches[1]
            }
        }
        if ($badWriters.Count -gt 0) {
            Add-Finding -Category 'Storage' -Id 'STO-VSS-002' -Severity 'MEDIUM' `
                -Title ("VSS-Writer mit Fehlern: {0}" -f ($badWriters -join ', ')) `
                -Recommendation 'Writer reparieren (Dienst neustarten), sonst schlagen Backups fehl.' `
                -FixCommands @('vssadmin list writers') | Out-Null
        }
    } else {
        Add-Finding -Category 'Storage' -Id 'STO-VSS-002' -Severity 'OK' -Title 'VSS-Writer ohne Fehler' | Out-Null
    }
}

function Test-Backup {
    if (Get-CommandSafe 'wbadmin.exe') {
        $r = Invoke-Native -FilePath 'wbadmin.exe' -Arguments @('get','versions') -TimeoutSec 60
        Save-Raw -Name 'WindowsServerBackup_Versions' -Content $r.Output -SubDir 'Commands' | Out-Null
        if ($r.Output -match 'Versions-ID|version identifier') {
            $dates = @([regex]::Matches($r.Output, '\d{2}/\d{2}/\d{4}') | ForEach-Object { try { [datetime]$_.Value } catch { $null } } | Where-Object { $_ })
            $newest = ($dates | Sort-Object -Descending | Select-Object -First 1)
            if ($newest) {
                $age = [math]::Round(((Get-Date) - $newest).TotalDays, 1)
                if ($age -gt 3) {
                    Add-Finding -Category 'Storage' -Id 'STO-BKP-001' -Severity 'HIGH' `
                        -Title ("Windows Server Backup: letzte Sicherung vor {0} Tagen" -f $age) `
                        -Evidence ("Neueste Version: {0}" -f $newest.ToString('yyyy-MM-dd')) `
                        -Recommendation 'Sicherungsplan pruefen - ohne aktuelles Backup ist keine Wiederherstellung moeglich.' | Out-Null
                } else {
                    Add-Finding -Category 'Storage' -Id 'STO-BKP-001' -Severity 'OK' `
                        -Title ("Windows Server Backup aktuell (letzte Sicherung vor {0} Tagen)" -f $age) | Out-Null
                }
            }
        } else {
            Add-Finding -Category 'Storage' -Id 'STO-BKP-001' -Severity 'MEDIUM' `
                -Title 'Keine Windows-Server-Backups gefunden' `
                -Recommendation 'Sicherungsstrategie pruefen (Windows Server Backup, Veeam, SQL-Backups, SAP-Backups). Dokumentieren, WAS gesichert wird.' | Out-Null
        }
    } else {
        Add-Finding -Category 'Storage' -Id 'STO-BKP-000' -Severity 'SKIPPED' `
            -Title 'wbadmin nicht verfuegbar (kein Windows Server Backup installiert)' `
            -Recommendation 'Backup-Loesung dokumentieren und letzte erfolgreiche Sicherung pruefen.' | Out-Null
    }

    # Backup-Ereignisse
    try {
        $evts = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Backup'; StartTime = (Get-Date).AddDays(-1 * $script:CtxEventDays) } -MaxEvents 100 -ErrorAction Stop)
        $errors = @($evts | Where-Object { $_.Level -in @(1, 2) })
        if ($errors.Count -gt 0) {
            Add-Finding -Category 'Storage' -Id 'STO-BKP-002' -Severity 'HIGH' `
                -Title ("Backup-Ereignisse mit Fehlern: {0}" -f $errors.Count) `
                -Detail (Trunc (($errors | Select-Object -First 5 | ForEach-Object { "ID {0}: {1}" -f $_.Id, (Trunc $_.Message 250) }) -join ' | ') 800) `
                -Recommendation 'Backup-Fehler beheben - ein fehlerhaftes Backup ist kein Backup.' | Out-Null
        }
    } catch { }
}

function Test-BitLocker {
    if (-not (Get-CommandSafe 'manage-bde.exe')) {
        Add-Finding -Category 'Storage' -Id 'STO-BL-000' -Severity 'SKIPPED' -Title 'manage-bde nicht verfuegbar - BitLocker-Pruefung uebersprungen' | Out-Null
        return
    }
    $r = Invoke-Native -FilePath 'manage-bde.exe' -Arguments @('-status') -TimeoutSec 60
    Save-Raw -Name 'BitLocker_Status' -Content $r.Output -SubDir 'Commands' | Out-Null
    $lines = @($r.Output -split "`r?`n" | Where-Object { $_ -match '\S' })
    $encrypted = @($lines | Where-Object { $_ -match 'Schutz Ein|Protection On' })
    $suspended = @($lines | Where-Object { $_ -match 'Schutz Aus|Protection Off' })
    if ($suspended.Count -gt 0) {
        Add-Finding -Category 'Storage' -Id 'STO-BL-001' -Severity 'MEDIUM' `
            -Title ("BitLocker: {0} Volume(s) ohne Schutz" -f $suspended.Count) `
            -Evidence (Trunc ($suspended -join ' | ') 500) `
            -Recommendation 'BitLocker-Schutz aktivieren oder bewusst deaktivieren (Richtlinie dokumentieren).' | Out-Null
    } elseif ($encrypted.Count -gt 0) {
        Add-Finding -Category 'Storage' -Id 'STO-BL-001' -Severity 'OK' `
            -Title ("BitLocker aktiv auf {0} Volume(s)" -f $encrypted.Count) | Out-Null
    } else {
        Add-Finding -Category 'Storage' -Id 'STO-BL-001' -Severity 'INFO' `
            -Title 'BitLocker nicht konfiguriert (Volumes unverschluesselt)' `
            -Recommendation 'Verschluesselung je nach Sicherheitsanforderung aktivieren; Recovery-Key sicher hinterlegen.' | Out-Null
    }
}

function Invoke-StorageChecks {
    Invoke-Check -Category 'Storage' -Name 'Volume-Gesundheit' -Script { Test-VolumeHealth }
    Invoke-Check -Category 'Storage' -Name 'Datentraeger-Gesundheit' -Script { Test-DiskHealth }
    Invoke-Check -Category 'Storage' -Name 'NTFS-Zustand' -Script { Test-NtfsDirty }
    Invoke-Check -Category 'Storage' -Name 'Schattenkopien & VSS-Writer' -Script { Test-ShadowCopies }
    Invoke-Check -Category 'Storage' -Name 'Backup-Status' -Script { Test-Backup }
    Invoke-Check -Category 'Storage' -Name 'BitLocker' -Script { Test-BitLocker }
}
