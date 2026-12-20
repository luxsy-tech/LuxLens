# ============================================================================
#  LuxLens - Checks.DeepNetwork.ps1
#  Deep Scan: latency/packet loss, SMB statistics, DNS timing, NIC offloads
# ============================================================================

function Test-DeepLatency {
    # Ziele: Gateway, eigener Domänen-DNS, gefundene DCs (falls vorhanden)
    $targets = @()
    try {
        Get-NetIPConfiguration -ErrorAction SilentlyContinue | ForEach-Object {
            $targets += @($_.IPv4DefaultGateway | ForEach-Object { $_.NextHop })
        }
    } catch { }
    if ($script:Ctx.PartOfDomain) {
        # /dsgetdc:<domain> als EIN Argument - sonst zeigt nltest nur den Hilfetest
        $nl = Invoke-Native -FilePath 'nltest.exe' -Arguments @('/dsgetdc:{0}' -f $script:Ctx.Domain) -TimeoutSec 20
        if ($nl.Output -match '\\\\\\(\S+)') { $targets += $Matches[1] }
    }
    $targets = @($targets | Where-Object { $_ } | Select-Object -Unique | Select-Object -First 4)

    if ($targets.Count -eq 0) {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-NET-LAT' -Severity 'SKIPPED' `
            -Title 'No test targets for latency check (no gateway/domain found)' | Out-Null
        return
    }

    $results = @()
    foreach ($t in $targets) {
        $r = Invoke-Native -FilePath 'ping.exe' -Arguments @('-n', '5', '-w', '2000', $t) -TimeoutSec 25
        $loss = 100
        $avg = $null
        if ($r.Output -match '(\d+)\s*% Verlust|\((\d+)% loss\)') {
            $loss = [int]$(if ($Matches[1]) { $Matches[1] } else { $Matches[2] })
        }
        if ($r.Output -match '(?:Mittelwert|Average) = (\d+)\s*ms') { $avg = [int]$Matches[1] }
        elseif ($r.Output -match '= (\d+)ms.*= (\d+)ms.*= (\d+)ms') { $avg = [int]$Matches[2] }
        $results += ("{0}: {1}% loss, avg {2} ms" -f $t, $loss, $(if ($null -ne $avg) { $avg } else { '?' }))
        $sev = 'OK'
        if ($loss -gt 5 -or ($null -ne $avg -and $avg -gt 20)) { $sev = 'MEDIUM' }
        if ($loss -gt 20 -or ($null -ne $avg -and $avg -gt 100)) { $sev = 'HIGH' }
        if ($sev -ne 'OK') {
            Add-Finding -Category 'DeepScan' -Id ("DEEP-NET-LAT-{0}" -f ($t -replace '[^a-zA-Z0-9]', '')) -Severity $sev `
                -Title ("Network latency to {0}: {1}% loss, {2} ms average" -f $t, $loss, $avg) `
                -Recommendation 'Check cabling/switch port/WiFi load/firewall inspection. Latency >20 ms or packet loss slows SMB/SQL/RDP noticeably.' | Out-Null
        }
    }
    Save-Raw -Name 'Deep_Latency' -Content ($results -join "`r`n") -SubDir 'DeepScan' | Out-Null
    Add-Finding -Category 'DeepScan' -Id 'DEEP-NET-LATSUM' -Severity 'INFO' `
        -Title ("Latency check: {0}" -f ($results -join '; ')) | Out-Null
}

function Test-DeepSmbAndTcp {
    # SMB-Sessions
    try {
        $sessions = @(Get-SmbSession -ErrorAction Stop)
        $open = @($sessions | Where-Object { $_.NumOpens -gt 0 })
        Add-Finding -Category 'DeepScan' -Id 'DEEP-NET-SMB' -Severity 'INFO' `
            -Title ("SMB sessions: {0} active ({1} with open files)" -f $sessions.Count, $open.Count) `
            -Evidence (Trunc (($sessions | Select-Object -First 5 | ForEach-Object { "{0} -> {1} ({2} opens)" -f $_.ClientComputerName, $_.ClientUserName, $_.NumOpens }) -join ' | ') 500) `
            -Recommendation 'Many sessions with many open files indicate high file server load; check for stale sessions.' | Out-Null
    } catch { }

    # TCP-Statistik (Retransmissionen)
    try {
        $tcp = Get-NetTCPStatistics -ErrorAction Stop
        $connFail = $tcp.ConnectionFailures
        $reset = $tcp.ConnectionResets
        $sev = 'OK'
        if ($connFail -gt 100 -or $reset -gt 500) { $sev = 'MEDIUM' }
        Add-Finding -Category 'DeepScan' -Id 'DEEP-NET-TCP' -Severity $sev `
            -Title ("TCP statistics: {0} connection failures, {1} resets, {2} segments received" -f $connFail, $reset, $tcp.SegmentsReceived) `
            -Recommendation $(if ($sev -ne 'OK') { 'Many connection errors/resets indicate network or firewall problems.' } else { 'OK.' }) | Out-Null
    } catch { }

    # DNS-Aufloesungszeit
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $ok = $false
    try { $null = Resolve-DnsName -Name 'www.microsoft.com' -QuickTimeout -ErrorAction Stop; $ok = $true } catch { }
    $sw.Stop()
    if ($ok) {
        $sev = if ($sw.ElapsedMilliseconds -gt 1500) { 'MEDIUM' } else { 'OK' }
        Add-Finding -Category 'DeepScan' -Id 'DEEP-NET-DNST' -Severity $sev `
            -Title ("DNS resolution time: {0} ms" -f $sw.ElapsedMilliseconds) `
            -Recommendation $(if ($sev -ne 'OK') { 'Slow DNS causes slow logons/connections - check DNS server load and forwarders.' } else { 'OK.' }) | Out-Null
    }
}

function Test-DeepNicOffload {
    try {
        $adapters = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' })
        $rows = @()
        foreach ($a in $adapters) {
            $props = @(Get-NetAdapterAdvancedProperty -Name $a.Name -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -match 'RSS|VMQ|Offload|Jumbo|Receive Side' -and $_.DisplayName -notmatch 'Header' })
            foreach ($p in $props) {
                $rows += ("{0} | {1} = {2}" -f $a.Name, $p.DisplayName, $p.DisplayValue)
            }
        }
        if ($rows.Count -gt 0) {
            Save-Raw -Name 'Deep_NIC_Advanced' -Content ($rows -join "`r`n") -SubDir 'DeepScan' | Out-Null
            $vmq = @($rows | Where-Object { $_ -match 'VMQ.*(aktiviert|enabled|Ein)' })
            if ($vmq.Count -gt 0 -and $adapters.Count -lt 4) {
                Add-Finding -Category 'DeepScan' -Id 'DEEP-NET-VMQ' -Severity 'LOW' `
                    -Title 'VMQ is enabled on physical NICs' `
                    -Evidence (Trunc ($vmq -join ' | ') 400) `
                    -Recommendation 'VMQ on single-port NICs is a known cause of low throughput/RDP freezes - consider disabling it.' | Out-Null
            }
            Add-Finding -Category 'DeepScan' -Id 'DEEP-NET-NIC' -Severity 'INFO' `
                -Title ("NIC advanced settings recorded ({0} entries)" -f $rows.Count) `
                -Recommendation 'Details in RawExports\DeepScan\Deep_NIC_Advanced.txt.' | Out-Null
        }
    } catch { }
}

function Invoke-DeepNetworkChecks {
    Invoke-Check -Category 'DeepScan' -Name 'Deep: latency & packet loss' -Script { Test-DeepLatency }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: SMB/TCP/DNS statistics' -Script { Test-DeepSmbAndTcp }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: NIC offload settings' -Script { Test-DeepNicOffload }
}
