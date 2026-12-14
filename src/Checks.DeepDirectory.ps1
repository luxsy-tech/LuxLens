# ============================================================================
#  LuxLens - Checks.DeepDirectory.ps1
#  Deep Scan: AD (replication latency, hygiene), RDS (profiles, printing), backup proof
# ============================================================================

function Test-DeepAdReplication {
    if (-not (Get-AdModuleAvailable)) { return }
    try {
        $meta = @(Get-ADReplicationPartnerMetadata -Target $env:COMPUTERNAME -Scope Domain -ErrorAction Stop)
        $slow = @($meta | Where-Object { $_.LastReplicationSuccess -lt (Get-Date).AddHours(-6) })
        if ($slow.Count -gt 0) {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-AD-SLOW' -Severity 'HIGH' `
                -Title ("AD: {0} replication partner(s) have not synced for over 6 hours" -f $slow.Count) `
                -Evidence (Trunc (($slow | ForEach-Object { "{0}: last success {1}" -f $_.Partner, $_.LastReplicationSuccess }) -join ' | ') 600) `
                -Recommendation 'Replication backlog means changes do not propagate - check connectivity/RPC and run repadmin /syncall.' | Out-Null
        } else {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-AD-SLOW' -Severity 'OK' `
                -Title ("AD replication: all {0} partner(s) synced within 6 hours" -f $meta.Count) | Out-Null
        }
    } catch { }

    # Geschuetzte Konten (AdminSDHolder) - ungewoehnlich viele?
    try {
        $protected = @(Search-ADAccount -AccountDisabled -UsersOnly -ErrorAction SilentlyContinue | Select-Object -First 1)
        $cnt = @(Get-ADUser -Filter 'adminCount -eq 1' -ResultSetSize 200 -ErrorAction Stop).Count
        Add-Finding -Category 'DeepScan' -Id 'DEEP-AD-PROT' -Severity 'INFO' `
            -Title ("AD: {0} accounts with AdminSDHolder protection (adminCount=1)" -f $cnt) `
            -Recommendation 'Protected accounts get their ACLs overwritten - review if every protected account should be.' | Out-Null
    } catch { }

    # Inaktive Computerkonten
    try {
        $stale = @(Search-ADAccount -AccountInactive -TimeSpan 180.00:00:00 -ComputersOnly -ErrorAction Stop)
        if ($stale.Count -gt 10) {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-AD-STALE' -Severity 'LOW' `
                -Title ("AD: {0} computer accounts inactive for over 180 days" -f $stale.Count) `
                -Recommendation 'Clean up stale computer accounts - they slow down searches and expand the attack surface.' | Out-Null
        }
    } catch { }
}

function Test-DeepAdDns {
    if (-not $script:Ctx.PartOfDomain) { return }
    # SRV records + DC-local DNS count
    try {
        $srv = Resolve-DnsName -Name ("_ldap._tcp.dc._msdcs.{0}" -f $script:Ctx.Domain) -Type SRV -ErrorAction Stop
        $ttl = ($srv | Measure-Object -Property TTL -Minimum).Minimum
        Add-Finding -Category 'DeepScan' -Id 'DEEP-AD-DNS' -Severity 'INFO' `
            -Title ("AD DNS: {0} DC SRV record(s), min TTL {1} s" -f @($srv).Count, $ttl) | Out-Null
    } catch {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-AD-DNS' -Severity 'HIGH' `
            -Title 'AD DNS: DC SRV records not resolvable' `
            -Recommendation 'Clients cannot find the domain - check the _msdcs zone and DNS server health on the DCs.' | Out-Null
    }
}

function Test-DeepRdsProfiles {
    # Installierte Druckertreiber (Spooler-Crash-Quelle)
    try {
        $drivers = @(Get-PrinterDriver -ErrorAction Stop)
        if ($drivers.Count -gt 10) {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-RDS-PRN' -Severity 'LOW' `
                -Title ("RDS/print: {0} printer drivers installed" -f $drivers.Count) `
                -Recommendation 'Many printer drivers are a common cause of spooler crashes on RDS hosts - use driver isolation and remove unused drivers.' | Out-Null
        }
    } catch { }

    # Spooler-Crashes
    try {
        $spool = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Service Control Manager'; StartTime = (Get-Date).AddDays(-1 * $script:CtxEventDays) } -MaxEvents 500 -ErrorAction Stop |
            Where-Object { $_.Message -match 'Spooler' -and $_.Id -in @(7031, 7034, 7023, 7000) })
        if ($spool.Count -gt 0) {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-RDS-SPOOL' -Severity 'MEDIUM' `
                -Title ("Print spooler problems: {0} events in the period" -f $spool.Count) `
                -Recommendation 'Spooler crashes interrupt printing for all users - check printer drivers (isolation) and the spool folder size.' | Out-Null
        }
    } catch { }

    # Benutzerprofile groessen
    try {
        $profPath = (Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' 'ProfilesDirectory' 'C:\Users')
        if (Test-Path $profPath) {
            $big = @(Get-ChildItem $profPath -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '^(Public|Default|All Users)' } | Select-Object -First 40 | ForEach-Object {
                $size = (Get-ChildItem $_.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
                if ($size -gt 2GB) { [pscustomobject]@{ Name = $_.Name; GB = [math]::Round($size / 1GB, 1) } }
            })
            if ($big.Count -gt 0) {
                Add-Finding -Category 'DeepScan' -Id 'DEEP-RDS-PROF' -Severity 'LOW' `
                    -Title ("Large user profiles: {0}" -f (($big | ForEach-Object { "{0} ({1} GB)" -f $_.Name, $_.GB }) -join ', ')) `
                    -Recommendation 'Large profiles slow down logon/logoff - use folder redirection, UPD or clean up profile data.' | Out-Null
            }
        }
    } catch { }
}

function Test-DeepBackupProof {
    $items = @()

    # Wiederherstellungspunkte
    try {
        $rp = @(Get-ComputerRestorePoint -ErrorAction Stop | Select-Object -First 3)
        if ($rp.Count -gt 0) {
            $items += ("restore points: {0} (newest {1})" -f $rp.Count, $rp[0].CreationTime)
        }
    } catch { }

    # Windows-Server-Backup
    if (Get-CommandSafe 'wbadmin.exe') {
        $wb = Invoke-Native -FilePath 'wbadmin.exe' -Arguments @('get', 'versions') -TimeoutSec 45
        if ($wb.Output -match 'Versions-ID|version identifier') {
            $dates = @([regex]::Matches($wb.Output, '\d{2}/\d{2}/\d{4}') | ForEach-Object { try { [datetime]$_.Value } catch { $null } } | Where-Object { $_ })
            if ($dates.Count -gt 0) {
                $newest = ($dates | Sort-Object -Descending | Select-Object -First 1)
                $items += ("WSB backups: {0} (newest {1})" -f $dates.Count, $newest.ToString('yyyy-MM-dd'))
            }
        } else {
            $items += 'WSB: no backups found'
        }
    }

    # VSS-Writer Fehler
    $w = Invoke-Native -FilePath 'vssadmin.exe' -Arguments @('list', 'writers') -TimeoutSec 45
    $badWriters = @()
    foreach ($block in ($w.Output -split "`r`n`r`n")) {
        if ($block -match 'Fehler|Error' -and $block -match 'Name:"([^"]+)"') { $badWriters += $Matches[1] }
    }
    if ($badWriters.Count -gt 0) { $items += ("VSS writer errors: {0}" -f ($badWriters -join ', ')) }

    if ($items.Count -eq 0) {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-BKP-000' -Severity 'SKIPPED' `
            -Title 'No backup evidence found (no restore points, no WSB, no data)' | Out-Null
        return
    }

    $hasBackup = ($items -join ' ') -match 'backups: \d+ \(newest'
    Add-Finding -Category 'DeepScan' -Id 'DEEP-BKP-001' -Severity $(if ($hasBackup) { 'OK' } else { 'MEDIUM' }) `
        -Title ("Backup evidence: {0}" -f ($items -join '; ')) `
        -Recommendation $(if ($hasBackup) { 'Backups exist - a periodic restore test is the only proof they really work.' } else { 'Set up a backup strategy and verify it with a restore test.' }) | Out-Null
}

function Invoke-DeepDirectoryChecks {
    Invoke-Check -Category 'DeepScan' -Name 'Deep: AD replication & hygiene' -Script { Test-DeepAdReplication }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: AD DNS records' -Script { Test-DeepAdDns }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: RDS profiles & printing' -Script { Test-DeepRdsProfiles }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: backup evidence' -Script { Test-DeepBackupProof }
}
