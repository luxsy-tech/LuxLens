# ============================================================================
#  LuxLens - Checks.PerfDiag.ps1
#  Performance diagnosis: WHY is the system slow for users?
#  Measures CPU/memory/disk over a sampling window, identifies top resource
#  consumers, background load and user-experience indicators - and derives a
#  verdict naming the primary bottleneck.
# ============================================================================

$script:PerfMetrics = @{}

function Invoke-PerfSampling {
    # Messfenster (~12 s): CPU, Speicher, Datentraeger + Prozess-CPU-Deltas
    $counterList = @(
        '\Processor(_Total)\% Processor Time'
        '\Processor(_Total)\% Privileged Time'
        '\Memory\Available MBytes'
        '\Memory\Pages/sec'
        '\PhysicalDisk(_Total)\Avg. Disk sec/Read'
        '\PhysicalDisk(_Total)\Avg. Disk sec/Write'
        '\PhysicalDisk(_Total)\Current Disk Queue Length'
    )
    $procBefore = @{}
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        try { $procBefore[$p.Id] = [double]$p.TotalProcessorTime.TotalMilliseconds } catch { }
    }
    $start = Get-Date

    $avg = @{}
    $sampled = $false
    $countersOk = $false
    try {
        $c = Get-Counter -Counter $counterList -SampleInterval 2 -MaxSamples 6 -ErrorAction Stop
        foreach ($cn in $counterList) {
            $vals = @($c.CounterSamples | Where-Object { $_.Path -like "*$($cn -replace '\\', '\\')*" -or $_.Path.EndsWith($cn.Split('\')[-1]) } | ForEach-Object { [double]$_.CookedValue })
            if ($vals.Count -gt 0) { $avg[$cn] = [math]::Round((($vals | Measure-Object -Average).Average), 3) }
        }
        $sampled = $true
        $countersOk = $true
    } catch {
        # Zaehler nicht verfuegbar: CPU/RAM via P/Invoke-Fallback messen
        try {
            if ('LuxPerf' -as [type]) {
                $t1 = [LuxPerf]::GetTimes()
                Start-Sleep -Seconds 6
                $t2 = [LuxPerf]::GetTimes()
                $total = ($t2[1] - $t1[1]) + ($t2[2] - $t1[2])
                if ($total -gt 0) {
                    $avg['\Processor(_Total)\% Processor Time'] = [math]::Round(100 - (($t2[0] - $t1[0]) / $total * 100), 1)
                    $sampled = $true
                }
                $load = [int][LuxPerf]::GetMemLoad()
                $totalMB = $script:Ctx.TotalRAM_GB * 1024
                $avg['\Memory\Available MBytes'] = [math]::Round($totalMB * (100 - $load) / 100, 0)
            }
        } catch { }
    }

    # Prozess-CPU ueber das Messfenster (Delta der Prozessorzeit)
    $topCpu = @()
    $elapsedMs = [math]::Max(1000, ((Get-Date) - $start).TotalMilliseconds)
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        try {
            $now = [double]$p.TotalProcessorTime.TotalMilliseconds
            if ($procBefore.ContainsKey($p.Id)) {
                $delta = $now - $procBefore[$p.Id]
                if ($delta -gt 100) {
                    $cores = [math]::Max(1, $script:Ctx.CPUCores)
                    $pct = [math]::Round(($delta / $elapsedMs) * 100 / $cores, 1)
                    if ($pct -ge 2) { $topCpu += [pscustomobject]@{ Name = $p.ProcessName; Pct = $pct } }
                }
            }
        } catch { }
    }
    $topCpu = @($topCpu | Sort-Object Pct -Descending | Select-Object -First 8)

    $topMem = @(Get-Process -ErrorAction SilentlyContinue | Sort-Object WorkingSet64 -Descending | Select-Object -First 8 | ForEach-Object {
        [pscustomobject]@{ Name = $_.ProcessName; MB = [math]::Round($_.WorkingSet64 / 1MB, 0) }
    })

    $script:PerfMetrics = @{
        Sampled = $sampled
        CountersOk = $countersOk
        Cpu = [double]$(if ($avg.ContainsKey('\Processor(_Total)\% Processor Time')) { $avg['\Processor(_Total)\% Processor Time'] } else { -1 })
        Priv = [double]$(if ($avg.ContainsKey('\Processor(_Total)\% Privileged Time')) { $avg['\Processor(_Total)\% Privileged Time'] } else { -1 })
        AvailMB = [double]$(if ($avg.ContainsKey('\Memory\Available MBytes')) { $avg['\Memory\Available MBytes'] } else { -1 })
        PagesPerSec = [double]$(if ($avg.ContainsKey('\Memory\Pages/sec')) { $avg['\Memory\Pages/sec'] } else { -1 })
        DiskReadMs = [double]$(if ($avg.ContainsKey('\PhysicalDisk(_Total)\Avg. Disk sec/Read')) { $avg['\PhysicalDisk(_Total)\Avg. Disk sec/Read'] * 1000 } else { -1 })
        DiskWriteMs = [double]$(if ($avg.ContainsKey('\PhysicalDisk(_Total)\Avg. Disk sec/Write')) { $avg['\PhysicalDisk(_Total)\Avg. Disk sec/Write'] * 1000 } else { -1 })
        DiskQueue = [double]$(if ($avg.ContainsKey('\PhysicalDisk(_Total)\Current Disk Queue Length')) { $avg['\PhysicalDisk(_Total)\Current Disk Queue Length'] } else { -1 })
        TopCpu = $topCpu
        TopMem = $topMem
    }
}

function Test-PerfResources {
    $m = $script:PerfMetrics
    if (-not $m.Sampled) {
        Add-Finding -Category 'Performance' -Id 'PERF-SAMPLE' -Severity 'MEDIUM' `
            -Title 'Performance measurement not possible (counters unavailable and fallback failed)' `
            -Recommendation 'Enable the "Performance Counter DLL Host" (pla) / counter service, then re-run - without measurements the bottleneck cannot be determined.' | Out-Null
    } elseif (-not $m.CountersOk) {
        Add-Finding -Category 'Performance' -Id 'PERF-SAMPLE' -Severity 'LOW' `
            -Title 'Only CPU/memory could be measured (performance counters unavailable)' `
            -Recommendation 'Enable the "Performance Counter DLL Host" (pla) / counter service for full disk/paging measurements.' | Out-Null
    }

    # CPU
    if ($m.Cpu -ge 0) {
        $sev = 'OK'
        if ($m.Cpu -ge 85) { $sev = 'HIGH' } elseif ($m.Cpu -ge 65) { $sev = 'MEDIUM' } elseif ($m.Cpu -ge 40) { $sev = 'LOW' }
        $privText = ''
        if ($m.Priv -ge 0) {
            $privText = ", kernel {0}%" -f $m.Priv
            if ($m.Priv -gt 30) { $sev = 'HIGH' }
        }
        Add-Finding -Category 'Performance' -Id 'PERF-CPU' -Severity $sev `
            -Title ("CPU load (measured over 12 s): {0}%{1}" -f $m.Cpu, $privText) `
            -Evidence ("Top CPU consumers: {0}" -f $(if ($m.TopCpu.Count) { (($m.TopCpu | ForEach-Object { "{0} {1}%" -f $_.Name, $_.Pct }) -join ', ') } else { 'none above 2%' })) `
            -Recommendation $(if ($sev -eq 'HIGH') { 'CPU is saturated - this directly slows down every user. Identify the top consumer (see evidence), schedule heavy jobs off-hours, or add CPU resources.' }
                elseif ($sev -eq 'MEDIUM') { 'CPU is frequently busy - users may notice slowness during peaks. Check top consumers and background jobs.' }
                elseif ($m.Priv -gt 30) { 'High kernel time points to driver/antivirus/filter driver overhead.' }
                else { 'CPU utilization is fine.' }) | Out-Null
    }

    # Speicher
    $totalMB = $script:Ctx.TotalRAM_GB * 1024
    if ($m.AvailMB -ge 0) {
        $availPct = [math]::Round($m.AvailMB / $totalMB * 100, 1)
        $sev = 'OK'
        if ($availPct -lt 3) { $sev = 'HIGH' } elseif ($availPct -lt 8) { $sev = 'MEDIUM' } elseif ($availPct -lt 15) { $sev = 'LOW' }
        $paging = ''
        if ($m.PagesPerSec -gt 0) { $paging = " | hard faults {0}/s" -f [math]::Round($m.PagesPerSec, 0) }
        if ($m.PagesPerSec -gt 1000) { $sev = 'HIGH' }
        Add-Finding -Category 'Performance' -Id 'PERF-MEM' -Severity $sev `
            -Title ("Memory pressure: {0} MB available of {1} GB ({2}%){3}" -f $m.AvailMB, $script:Ctx.TotalRAM_GB, $availPct, $paging) `
            -Evidence ("Top memory consumers: {0}" -f (($m.TopMem | Select-Object -First 5 | ForEach-Object { "{0} {1} MB" -f $_.Name, $_.MB }) -join ', ')) `
            -Recommendation $(if ($sev -eq 'HIGH') { 'The system is paging - users experience freezes and slow application starts. Close/limit memory hogs (see evidence), add RAM, or check for memory leaks.' }
                elseif ($sev -eq 'MEDIUM') { 'Memory is getting tight - performance degrades when it runs out. Monitor the top consumers.' }
                else { 'Memory is sufficient.' }) | Out-Null
    }

    # Datentraeger
    if ($m.DiskReadMs -ge 0 -or $m.DiskWriteMs -ge 0) {
        $ms = [math]::Max($m.DiskReadMs, $m.DiskWriteMs)
        $sev = 'OK'
        if ($ms -ge 50 -or $m.DiskQueue -ge 4) { $sev = 'HIGH' }
        elseif ($ms -ge 25 -or $m.DiskQueue -ge 2) { $sev = 'MEDIUM' }
        elseif ($ms -ge 15) { $sev = 'LOW' }
        Add-Finding -Category 'Performance' -Id 'PERF-DISK' -Severity $sev `
            -Title ("Disk latency (measured): read {0} ms, write {1} ms, queue {2}" -f $m.DiskReadMs, $m.DiskWriteMs, $m.DiskQueue) `
            -Recommendation $(if ($sev -eq 'HIGH') { 'Storage is the bottleneck: every file/database/logon operation is slow. Check disk tier (HDD vs SSD), RAID rebuilds, and move hot data to faster storage.' }
                elseif ($sev -eq 'MEDIUM') { 'Disk latency is elevated - users notice slow file access and logons. Reduce I/O load or upgrade storage.' }
                else { 'Disk latency is fine.' }) | Out-Null
    }
}

function Test-PerfTopConsumers {
    $m = $script:PerfMetrics
    if ($m.TopCpu.Count -eq 0) { return }
    $top = $m.TopCpu | Select-Object -First 3
    $hint = ''
    foreach ($t in $top) {
        switch -Regex ($t.Name) {
            'MsMpEng|MpCmdRun' { $hint = 'Antivirus scanning is consuming CPU - consider scan schedules and exclusions for data drives.' }
            'sqlservr'         { $hint = 'SQL Server is consuming CPU - check for expensive queries/jobs (see SQL deep scan).' }
            'backup|wbengine|Veeam|shadow' { $hint = 'A backup job is running - schedule it outside business hours.' }
            'SearchIndexer|SearchProtocolHost' { $hint = 'Windows Search indexing is active - exclude data volumes or reschedule.' }
            'B1i|ServiceLayer|java' { $hint = 'SAP components are busy - check B1i/Service Layer logs and Java heap.' }
            'defrag|Optimize'  { $hint = 'Disk optimization/defrag is running - it slows the system while running.' }
            'TiWorker|TrustedInstaller|wuauclt' { $hint = 'Windows Update is installing in the background - expect temporary slowness.' }
        }
        if ($hint) { break }
    }
    Add-Finding -Category 'Performance' -Id 'PERF-TOP' -Severity $(if ($hint) { 'MEDIUM' } else { 'INFO' }) `
        -Title ("Top CPU consumers during measurement: {0}" -f (($top | ForEach-Object { "{0} ({1}%)" -f $_.Name, $_.Pct }) -join ', ')) `
        -Evidence $hint `
        -Recommendation $(if ($hint) { $hint } else { 'Identify unusual processes - each percent of CPU is shared by all users.' }) | Out-Null
}

function Test-PerfBackgroundLoad {
    # Laufende Wartung/Jobs, die das System fuer die User verlangsamen
    $heavy = @()
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'wbengine|Veeam|defrag|Optimize|TiWorker|TrustedInstaller|MsMpEng|SearchIndexer|sqlservr|java|B1i' })) {
        $heavy += ("{0} ({1} MB)" -f $p.ProcessName, [math]::Round($p.WorkingSet64 / 1MB, 0))
    }
    $running = @()
    try {
        $running = @(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.State -eq 'Running' } | Select-Object -First 8 | ForEach-Object { "{0}{1}" -f $_.TaskPath, $_.TaskName })
    } catch { }

    if ($heavy.Count -gt 0 -or $running.Count -gt 0) {
        $sev = if ($heavy.Count -gt 2) { 'MEDIUM' } else { 'LOW' }
        Add-Finding -Category 'Performance' -Id 'PERF-BG' -Severity $sev `
            -Title ("Background load running right now: {0}" -f ($heavy -join ', ')) `
            -Evidence ("Running scheduled tasks: {0}" -f $(if ($running.Count) { ($running -join '; ') } else { 'none' })) `
            -Recommendation 'Maintenance/backup/AV/indexing jobs consume the same resources as the users - schedule them outside business hours.' | Out-Null
    } else {
        Add-Finding -Category 'Performance' -Id 'PERF-BG' -Severity 'OK' `
            -Title 'No heavy background jobs running at the moment' | Out-Null
    }

    # Energieplan (CPU-Drosselung?)
    $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/getactivescheme') -TimeoutSec 20
    if ($r.Output -match '(?i)ausbalanciert|balanced') {
        Add-Finding -Category 'Performance' -Id 'PERF-POWER' -Severity 'MEDIUM' `
            -Title 'Power plan is "Balanced" - CPU may be throttled under load' `
            -Recommendation 'Switch to the High performance power plan (Performance tab) for servers/RDS hosts - noticeable for users with short bursts.' `
            -FixCommands @('powercfg.exe /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c') | Out-Null
    }
}

function Test-PerfUserExperience {
    # Was merken die User? Anmelde-/Anwendungsprobleme + Netzwerk-Latenz
    $hangs = @()
    try {
        $hangs = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1002; StartTime = (Get-Date).AddDays(-3) } -MaxEvents 20 -ErrorAction Stop)
    } catch { }
    if ($hangs.Count -gt 0) {
        Add-Finding -Category 'Performance' -Id 'PERF-UX-HANG' -Severity 'MEDIUM' `
            -Title ("Applications hanging (event 1002): {0} in the last 3 days" -f $hangs.Count) `
            -Evidence (Trunc (($hangs | Select-Object -First 3 | ForEach-Object { $_.Message -replace "`r`n", ' ' }) -join ' | ') 500) `
            -Recommendation 'Users experience "not responding" - correlate with CPU/disk/memory measurements above.' | Out-Null
    }

    # RDP-Sitzungen (User-Last)
    $qw = Invoke-Native -FilePath 'qwinsta.exe' -TimeoutSec 20
    $sessCount = @($qw.Output -split "`r?`n" | Where-Object { $_ -match '\s(Active|Disc)\s' }).Count
    if ($sessCount -gt 0) {
        Add-Finding -Category 'Performance' -Id 'PERF-UX-SESS' -Severity 'INFO' `
            -Title ("User sessions currently on this system: {0}" -f $sessCount) `
            -Recommendation 'On multi-session hosts all users share CPU/RAM/disk - multiply the measured load accordingly.' | Out-Null
    }

    # Netzwerk-Latenz zum Gateway (Dateiserver-/Anmelde-Spürbarkeit)
    $gw = $null
    try { $gw = (Get-NetIPConfiguration -ErrorAction Stop | Select-Object -First 1).IPv4DefaultGateway.NextHop } catch { }
    if ($gw) {
        $ping = Invoke-Native -FilePath 'ping.exe' -Arguments @('-n', '3', '-w', '2000', $gw) -TimeoutSec 15
        if ($ping.Output -match '(?:Mittelwert|Average) = (\d+)\s*ms') {
            $lat = [int]$Matches[1]
            $sev = if ($lat -gt 50) { 'MEDIUM' } else { 'OK' }
            Add-Finding -Category 'Performance' -Id 'PERF-UX-NET' -Severity $sev `
                -Title ("Network latency to gateway {0}: {1} ms average" -f $gw, $lat) `
                -Recommendation $(if ($sev -ne 'OK') { 'High network latency slows file shares, logons and remote apps - check cabling/switch/WiFi.' } else { 'Network latency is fine.' }) | Out-Null
        }
    }
}

function Test-PerfVerdict {
    $m = $script:PerfMetrics
    $causes = New-Object System.Collections.ArrayList

    if ($m.Cpu -ge 85) { [void]$causes.Add(@{ S = 'HIGH'; T = ("CPU saturated ({0}%)" -f $m.Cpu) }) }
    elseif ($m.Cpu -ge 65) { [void]$causes.Add(@{ S = 'MEDIUM'; T = ("CPU frequently busy ({0}%)" -f $m.Cpu) }) }
    if ($m.Priv -ge 30) { [void]$causes.Add(@{ S = 'HIGH'; T = ("high kernel time ({0}%) - driver/AV overhead" -f $m.Priv) }) }

    $availPct = if ($m.AvailMB -ge 0) { [math]::Round($m.AvailMB / ($script:Ctx.TotalRAM_GB * 1024) * 100, 1) } else { 100 }
    if ($availPct -lt 3 -or $m.PagesPerSec -gt 1000) { [void]$causes.Add(@{ S = 'HIGH'; T = ("memory pressure (paging {0} faults/s, {1}% free)" -f [math]::Round($m.PagesPerSec, 0), $availPct) }) }
    elseif ($availPct -lt 8) { [void]$causes.Add(@{ S = 'MEDIUM'; T = ("memory getting tight ({0}% free)" -f $availPct) }) }

    $ms = [math]::Max($m.DiskReadMs, $m.DiskWriteMs)
    if ($ms -ge 50 -or $m.DiskQueue -ge 4) { [void]$causes.Add(@{ S = 'HIGH'; T = ("disk latency {0} ms / queue {1} - storage bottleneck" -f $ms, $m.DiskQueue) }) }
    elseif ($ms -ge 25 -or $m.DiskQueue -ge 2) { [void]$causes.Add(@{ S = 'MEDIUM'; T = ("elevated disk latency ({0} ms)" -f $ms) }) }

    if ($m.TopCpu.Count -gt 0) {
        $t = $m.TopCpu[0]
        if ($t.Pct -ge 30) { [void]$causes.Add(@{ S = 'MEDIUM'; T = ("process {0} consumes {1}% CPU" -f $t.Name, $t.Pct) }) }
    }

    if ($causes.Count -eq 0) {
        if (-not $m.Sampled) {
            Add-Finding -Category 'Performance' -Id 'PERF-VERDICT' -Severity 'MEDIUM' `
                -Title 'Performance verdict: bottleneck CANNOT be determined (no measurement data)' `
                -Recommendation 'Re-run the analysis with working performance counters (see PERF-SAMPLE). Until then use the top consumers and background load findings as indicators.' | Out-Null
        } else {
            Add-Finding -Category 'Performance' -Id 'PERF-VERDICT' -Severity 'OK' `
                -Title 'Performance verdict: no resource bottleneck measured (CPU/memory/disk are fine)' `
                -Recommendation 'If users still report slowness, look at logon/profile duration (Deep Scan), network latency to file servers, or specific applications - the bottleneck is likely outside this host.' | Out-Null
        }
        return
    }

    $worst = 'INFO'
    foreach ($c in $causes) { if (@('HIGH','MEDIUM','LOW') -contains $c.S -and @('INFO') -contains $worst) { $worst = $c.S } }
    foreach ($c in $causes) {
        if ($c.S -eq 'HIGH') { $worst = 'HIGH' }
        elseif ($c.S -eq 'MEDIUM' -and $worst -ne 'HIGH') { $worst = 'MEDIUM' }
    }

    Add-Finding -Category 'Performance' -Id 'PERF-VERDICT' -Severity $worst `
        -Title ("Performance verdict - why the system feels slow: {0}" -f (($causes | ForEach-Object { $_.T }) -join '; ')) `
        -Evidence ("Measured over a 12 second window on {0}." -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) `
        -Recommendation 'Fix the causes listed first - the measurement above shows what the users are waiting for. The Performance tab contains the matching quick fixes and profiles.' | Out-Null
}

function Invoke-PerfDiagChecks {
    Invoke-Check -Category 'Performance' -Name 'Performance: resource measurement (12 s window)' -Script { Invoke-PerfSampling; Test-PerfResources }
    Invoke-Check -Category 'Performance' -Name 'Performance: top consumers & background load' -Script { Test-PerfTopConsumers; Test-PerfBackgroundLoad }
    Invoke-Check -Category 'Performance' -Name 'Performance: user experience indicators' -Script { Test-PerfUserExperience }
    Invoke-Check -Category 'Performance' -Name 'Performance: verdict' -Script { Test-PerfVerdict }
}
