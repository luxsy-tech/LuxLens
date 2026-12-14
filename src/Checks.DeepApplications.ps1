# ============================================================================
#  LuxLens - Checks.DeepApplications.ps1
#  Deep Scan: SQL Server (waits, indexes, tempdb), SAP Business One (logs, license)
# ============================================================================

function Test-DeepSqlWaits {
    if (-not (Get-CommandSafe 'sqlcmd.exe')) { return }
    foreach ($inst in @($script:SqlInstances)) {
        $q = "SET NOCOUNT ON; SELECT TOP 5 wait_type + '|' + CAST(wait_time_ms/1000 AS varchar) + '|' + CAST(waiting_tasks_count AS varchar) FROM sys.dm_os_wait_stats WHERE wait_type NOT LIKE '%SLEEP%' AND wait_type NOT LIKE '%IDLE%' AND wait_type NOT IN ('CLR_SEMAPHORE','LAZYWRITER_SLEEP','RESOURCE_QUEUE','SLEEP_TASK','SQLTRACE_BUFFER_FLUSH','WAITFOR','LOGMGR_QUEUE','CHECKPOINT_QUEUE','REQUEST_FOR_DEADLOCK_SEARCH','TRACE_TABLE','XE_DISPATCHER_WAIT','BROKER_TO_FLUSH','BROKER_TASK_STOP','CLR_MANUAL_EVENT','CLR_AUTO_EVENT','DISPATCHER_QUEUE_SEMAPHORE','FT_IFTS_SCHEDULER_IDLE_WAIT','XE_DISPATCHER_JOIN','SQLTRACE_INCREMENTAL_FLUSH_SLEEP','ONDEMAND_TASK_QUEUE','BROKER_EVENTHANDLER','SLEEP_BPOOL_FLUSH','SP_SERVER_DIAGNOSTICS_SLEEP','HADR_FILESTREAM_IOMGR_IOCOMPLETION') ORDER BY wait_time_ms DESC"
        $r = Invoke-SqlQuery -InstanceName $inst.Name -Query $q -TimeoutSec 60
        if ($r -and $r.Ok -and $r.Data.Count -gt 0) {
            $top = ($r.Data | ForEach-Object { ($_ -split '\|')[0] }) -join ', '
            Add-Finding -Category 'DeepScan' -Id ("DEEP-SQL-WAIT-{0}" -f ($inst.Name -replace '\W', '_')) -Severity 'INFO' `
                -Title ("SQL top wait types ({0}): {1}" -f $inst.Name, $top) `
                -Evidence (Trunc ($r.Data -join ' | ') 600) `
                -Recommendation 'Wait types show the bottleneck: CXPACKET/LATCH = parallelism, PAGEIOLATCH = disk, WRITELOG = log file, SOS_SCHEDULER = CPU.' | Out-Null
        }
    }
}

function Test-DeepSqlIndexes {
    if (-not (Get-CommandSafe 'sqlcmd.exe')) { return }
    foreach ($inst in @($script:SqlInstances)) {
        # Stark fragmentierte Indizes (>30 %, grosse Tabellen)
        $q = "SET NOCOUNT ON; SELECT TOP 8 DB_NAME(ips.database_id) + '.' + OBJECT_NAME(ips.object_id, ips.database_id) + '|' + i.name + '|' + CAST(ips.avg_fragmentation_in_percent AS varchar) FROM sys.dm_db_index_physical_stats(NULL, NULL, NULL, NULL, 'LIMITED') ips JOIN sys.indexes i ON i.object_id = ips.object_id AND i.index_id = ips.index_id WHERE ips.avg_fragmentation_in_percent > 30 AND ips.page_count > 1000 ORDER BY ips.avg_fragmentation_in_percent DESC"
        $r = Invoke-SqlQuery -InstanceName $inst.Name -Query $q -TimeoutSec 120
        if ($r -and $r.Ok -and $r.Data.Count -gt 0) {
            Add-Finding -Category 'DeepScan' -Id ("DEEP-SQL-IDX-{0}" -f ($inst.Name -replace '\W', '_')) -Severity 'MEDIUM' `
                -Title ("SQL: {0} fragmented indexes (>30%)" -f $r.Data.Count) `
                -Evidence (Trunc (($r.Data | Select-Object -First 5) -join ' | ') 700) `
                -Recommendation 'Rebuild/reorganize the listed indexes (maintenance plan). Fragmented indexes slow down queries noticeably.' | Out-Null
        }

        # TempDB: Dateianzahl vs. Kerne
        $q2 = "SET NOCOUNT ON; SELECT COUNT(*) FROM tempdb.sys.database_files WHERE type_desc = 'ROWS'"
        $r2 = Invoke-SqlQuery -InstanceName $inst.Name -Query $q2 -TimeoutSec 45
        if ($r2 -and $r2.Ok -and $r2.Data.Count -gt 0) {
            $files = [int]($r2.Data[0].Trim())
            $cores = [Math]::Max(1, $script:Ctx.CPUCores)
            if ($files -lt [Math]::Min(8, $cores)) {
                Add-Finding -Category 'DeepScan' -Id ("DEEP-SQL-TMPDB-{0}" -f ($inst.Name -replace '\W', '_')) -Severity 'LOW' `
                    -Title ("SQL: tempdb has only {0} data file(s) ({1} cores)" -f $files, $cores) `
                    -Recommendation 'Create one tempdb data file per core (max 8) with equal size - reduces tempdb contention.' | Out-Null
            }
        }
    }
}

function Test-DeepSqlMaintenance {
    if (-not (Get-CommandSafe 'sqlcmd.exe')) { return }
    foreach ($inst in @($script:SqlInstances)) {
        # Lange laufende Requests
        $q = "SET NOCOUNT ON; SELECT TOP 5 DB_NAME(r.database_id) + '|' + r.status + '|' + CAST(r.wait_time/1000 AS varchar) + '|' + LEFT(ISNULL(t.text,''), 120) FROM sys.dm_exec_requests r CROSS APPLY sys.dm_exec_sql_text(r.sql_handle) t WHERE r.status IN ('running','suspended') AND r.wait_time > 60000"
        $r = Invoke-SqlQuery -InstanceName $inst.Name -Query $q -TimeoutSec 45
        if ($r -and $r.Ok -and $r.Data.Count -gt 0) {
            Add-Finding -Category 'DeepScan' -Id ("DEEP-SQL-LONG-{0}" -f ($inst.Name -replace '\W', '_')) -Severity 'MEDIUM' `
                -Title ("SQL: {0} request(s) running/suspended longer than 60 s" -f $r.Data.Count) `
                -Evidence (Trunc ($r.Data -join ' | ') 700) `
                -Recommendation 'Long-running queries block users - optimize indexes/queries or schedule them off-hours.' | Out-Null
        }

        # Fehlende Indizes (Top-Empfehlungen)
        $q2 = "SET NOCOUNT ON; SELECT TOP 5 'missing index' + '|' + CAST(migs.user_seeks + migs.user_scans AS varchar) + '|' + mid.statement FROM sys.dm_db_missing_index_details mid JOIN sys.dm_db_missing_index_groups mig ON mid.index_handle = mig.index_handle JOIN sys.dm_db_missing_index_group_stats migs ON mig.index_group_handle = migs.group_handle ORDER BY migs.avg_user_impact DESC"
        $r2 = Invoke-SqlQuery -InstanceName $inst.Name -Query $q2 -TimeoutSec 45
        if ($r2 -and $r2.Ok -and $r2.Data.Count -gt 0) {
            Add-Finding -Category 'DeepScan' -Id ("DEEP-SQL-MISS-{0}" -f ($inst.Name -replace '\W', '_')) -Severity 'LOW' `
                -Title ("SQL: {0} recommended missing indexes" -f $r2.Data.Count) `
                -Evidence (Trunc ($r2.Data -join ' | ') 600) `
                -Recommendation 'Review and create the suggested indexes (test first - each index costs write performance).' | Out-Null
        }
    }
}

function Test-DeepSapLogs {
    $e = $script:SapEnv
    if (-not $e -or -not $e.Detected) { return }
    $cutoff = (Get-Date).AddDays(-1 * $script:CtxLogDays)
    $logFiles = @()
    foreach ($root in @($e.LogRoots)) {
        try {
            $logFiles += @(Get-ChildItem -LiteralPath $root -Recurse -File -Depth 6 -Include *.log, *.txt, *.trc -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -gt $cutoff -and $_.Length -lt 300MB })
        } catch { }
    }
    if ($logFiles.Count -eq 0) { return }

    # Lizenzablauf / Zertifikatsablauf suchen
    $licenseHits = @()
    foreach ($f in ($logFiles | Select-Object -First 25)) {
        try {
            $tail = Get-Content -LiteralPath $f.FullName -Tail 300 -ErrorAction Stop
            $licenseHits += @($tail | Where-Object { $_ -match '(?i)licen[cs]e.*(expir|ablauf|valid|gueltig)' })
        } catch { }
    }
    if ($licenseHits.Count -gt 0) {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-SAP-LIC' -Severity 'HIGH' `
            -Title ("SAP: license-related messages found ({0})" -f $licenseHits.Count) `
            -Evidence (Trunc (($licenseHits | Select-Object -First 4) -join ' | ') 600) `
            -Recommendation 'Check license expiry in the License Manager/SLD and renew in time - expired licenses block all users.' | Out-Null
    }

    # Fehlerkategorien in SAP-Logs
    $cats = @{ Exception = 0; 'Connection' = 0; 'OutOfMemory' = 0; 'Certificate|SSL|TLS' = 0; 'Database|SQL' = 0 }
    foreach ($f in ($logFiles | Select-Object -First 25)) {
        try {
            $tail = Get-Content -LiteralPath $f.FullName -Tail 300 -ErrorAction Stop
            foreach ($k in @($cats.Keys)) {
                $cats[$k] += @($tail | Where-Object { $_ -match ("(?i){0}" -f $k) }).Count
            }
        } catch { }
    }
    $relevant = @($cats.GetEnumerator() | Where-Object { $_.Value -gt 3 })
    if ($relevant.Count -gt 0) {
        $summary = ($relevant | ForEach-Object { "{0}: {1}" -f $_.Key, $_.Value }) -join ', '
        Add-Finding -Category 'DeepScan' -Id 'DEEP-SAP-CAT' -Severity 'MEDIUM' `
            -Title ("SAP: recurring error patterns in logs ({0})" -f $summary) `
            -Recommendation 'Analyze the matching log sections in RawExports\SAP\Logs\. Recurring patterns point to the root cause (DB, memory, certificates, connections).' | Out-Null
    }
}

function Test-DeepSapPorts {
    $e = $script:SapEnv
    if (-not $e -or -not $e.Detected) { return }
    foreach ($port in @(40000, 8080)) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $ok = $false
        try {
            $tcp = New-Object System.Net.Sockets.TcpClient
            $task = $tcp.ConnectAsync('127.0.0.1', $port)
            $ok = $task.Wait(3000)
            $tcp.Close()
        } catch { $ok = $false }
        $sw.Stop()
        $listening = [bool](Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue)
        if ($listening) {
            $sev = if ($sw.ElapsedMilliseconds -gt 1500) { 'MEDIUM' } else { 'OK' }
            Add-Finding -Category 'DeepScan' -Id ("DEEP-SAP-PORT-{0}" -f $port) -Severity $sev `
                -Title ("SAP port {0}: response time {1} ms" -f $port, $sw.ElapsedMilliseconds) `
                -Recommendation $(if ($sev -ne 'OK') { 'Slow service response - check server load, DB access and Java heap (B1i/Service Layer).' } else { 'OK.' }) | Out-Null
        }
    }
}

function Invoke-DeepApplicationChecks {
    Invoke-Check -Category 'DeepScan' -Name 'Deep: SQL wait types & indexes' -Script { Test-DeepSqlWaits; Test-DeepSqlIndexes }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: SQL maintenance (long queries, missing indexes)' -Script { Test-DeepSqlMaintenance }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: SAP log patterns & license' -Script { Test-DeepSapLogs }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: SAP service response times' -Script { Test-DeepSapPorts }
}
