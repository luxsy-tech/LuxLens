# ============================================================================
#  LuxLens - Checks.DeepStorage.ps1
#  Deep Scan: disk latency/counters, storage spaces, SSD wear, sector size
# ============================================================================

function Test-DeepDiskLatency {
    try {
        $c = Get-Counter -Counter @('\PhysicalDisk(_Total)\Avg. Disk sec/Read', '\PhysicalDisk(_Total)\Avg. Disk sec/Write', '\PhysicalDisk(_Total)\Current Disk Queue Length') -SampleInterval 2 -MaxSamples 3 -ErrorAction Stop
        $read = ($c.CounterSamples | Where-Object { $_.Path -match 'sec/Read' } | Measure-Object -Property CookedValue -Average).Average
        $write = ($c.CounterSamples | Where-Object { $_.Path -match 'sec/Write' } | Measure-Object -Property CookedValue -Average).Average
        $queue = ($c.CounterSamples | Where-Object { $_.Path -match 'Queue' } | Measure-Object -Property CookedValue -Average).Average
        $msRead = [math]::Round($read * 1000, 1)
        $msWrite = [math]::Round($write * 1000, 1)
        $sev = 'OK'
        if ($msRead -gt 25 -or $msWrite -gt 25 -or $queue -gt 2) { $sev = 'MEDIUM' }
        if ($msRead -gt 50 -or $msWrite -gt 50 -or $queue -gt 5) { $sev = 'HIGH' }
        Add-Finding -Category 'DeepScan' -Id 'DEEP-STOR-LAT' -Severity $sev `
            -Title ("Disk latency: read {0} ms, write {1} ms, queue {2}" -f $msRead, $msWrite, [math]::Round($queue, 2)) `
            -Recommendation $(if ($sev -ne 'OK') { 'High latency/queue means storage is the bottleneck - affects SQL, SMB, RDS logons. Check disk tier/RAID/load.' } else { 'Latency OK (target: <25 ms, queue <2).' }) | Out-Null
    } catch {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-STOR-LAT' -Severity 'SKIPPED' -Title 'Disk performance counters not available' | Out-Null
    }
}

function Test-DeepStorageSpaces {
    try {
        $pd = @(Get-PhysicalDisk -ErrorAction Stop)
        $bad = @($pd | Where-Object { $_.HealthStatus -ne 'Healthy' })
        $worn = @($pd | Where-Object { $_.MediaType -eq 'SSD' -and $_.Wear -ne $null -and $_.Wear -gt 80 })
        if ($worn.Count -gt 0) {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-STOR-WEAR' -Severity 'HIGH' `
                -Title ("SSD wear critical: {0} disk(s) >80% wear" -f $worn.Count) `
                -Evidence (Trunc (($worn | ForEach-Object { "{0}: wear {1}%" -f $_.FriendlyName, $_.Wear }) -join ' | ') 400) `
                -Recommendation 'Replace the worn SSDs soon - wear means imminent write failures.' | Out-Null
        }
        $jobs = @()
        try { $jobs = @(Get-StorageJob -ErrorAction Stop | Where-Object { $_.JobState -eq 'Running' }) } catch { }
        if ($jobs.Count -gt 0) {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-STOR-JOB' -Severity 'MEDIUM' `
                -Title ("Storage maintenance running: {0} job(s) (e.g. rebuild/parity)" -f $jobs.Count) `
                -Evidence (Trunc (($jobs | ForEach-Object { "{0}: {1} {2}%" -f $_.FriendlyName, $_.JobType, $_.PercentCompleted }) -join ' | ') 400) `
                -Recommendation 'Performance is reduced while rebuilds run - verify completion.' | Out-Null
        }
        if ($bad.Count -eq 0 -and $jobs.Count -eq 0) {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-STOR-SP' -Severity 'OK' `
                -Title ("Physical disks healthy ({0} disks), no storage jobs running" -f $pd.Count) | Out-Null
        }
    } catch { }
}

function Test-DeepSectorTrim {
    try {
        $fsutil = Invoke-Native -FilePath 'fsutil.exe' -Arguments @('behavior', 'query', 'DisableDeleteNotify') -TimeoutSec 15
        $trimOff = ($fsutil.Output -match 'DisableDeleteNotify = 1|DisableDeleteNotify = 1')
        Add-Finding -Category 'DeepScan' -Id 'DEEP-STOR-TRIM' -Severity $(if ($trimOff) { 'MEDIUM' } else { 'OK' }) `
            -Title ("TRIM (delete notification): {0}" -f $(if ($trimOff) { 'DISABLED - SSD performance degrades over time' } else { 'enabled' })) `
            -Recommendation $(if ($trimOff) { 'Enable TRIM: fsutil behavior set DisableDeleteNotify 0' } else { 'OK.' }) `
            -FixCommands @('fsutil.exe behavior set DisableDeleteNotify 0') | Out-Null
    } catch { }

    try {
        $disks = @(Get-Disk -ErrorAction Stop | Where-Object { $_.Number -ne $null })
        $hybrid = @($disks | Where-Object { $_.LogicalSectorSize -ne $_.PhysicalSectorSize })
        if ($hybrid.Count -gt 0) {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-STOR-SEC' -Severity 'LOW' `
                -Title ("Advanced format (512e) disks: {0}" -f (($hybrid | ForEach-Object { $_.FriendlyName }) -join ', ')) `
                -Recommendation 'Ensure partitions are 4K-aligned (they are by default on modern Windows) for best performance.' | Out-Null
        }
    } catch { }
}

function Test-DeepDedup {
    try {
        $dd = Get-DedupStatus -ErrorAction Stop
        if ($dd) {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-STOR-DDUP' -Severity 'INFO' `
                -Title ("Data deduplication: {0} volumes, {1} GB saved" -f @($dd).Count, [math]::Round((($dd | Measure-Object -Property SavedSpace -Sum).Sum / 1GB), 1)) `
                -Recommendation 'Dedup jobs (optimization/scrubbing) consume I/O - schedule outside business hours.' | Out-Null
        }
    } catch { }
}

function Invoke-DeepStorageChecks {
    Invoke-Check -Category 'DeepScan' -Name 'Deep: disk latency & queue' -Script { Test-DeepDiskLatency }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: storage spaces & wear' -Script { Test-DeepStorageSpaces }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: TRIM & sector size' -Script { Test-DeepSectorTrim }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: deduplication' -Script { Test-DeepDedup }
}
