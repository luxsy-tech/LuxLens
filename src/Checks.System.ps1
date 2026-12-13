# ============================================================================
#  LuxLens - Checks.System.ps1
#  Betriebssystem, Updates, Ressourcen, Zeit, Rollen, IIS
# ============================================================================

function Test-OsUptime {
    $days = $script:Ctx.UptimeDays
    if ($days -gt 60) {
        Add-Finding -Category 'System' -Id 'SYS-UPTIME-001' -Severity 'MEDIUM' `
            -Title ("System has been running for {0} days without a restart" -f $days) `
            -Detail ("Last boot: {0}" -f $script:Ctx.LastBoot.ToString('yyyy-MM-dd HH:mm:ss')) `
            -Recommendation 'Long-running systems accumulate updates, memory leaks and time drifts. Plan a maintenance window for a restart.' | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-UPTIME-001' -Severity 'OK' `
            -Title ("Uptime normal: {0} days (boot {1})" -f $days, $script:Ctx.LastBoot.ToString('yyyy-MM-dd HH:mm')) `
            -Detail "Regular restarts are present." | Out-Null
    }
}

function Test-PendingReboot {
    $reasons = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
        $reasons += 'Component Based Servicing (CBS) reports a pending restart'
    }
    $pendingRename = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' 'PendingFileRenameOperations'
    if ($pendingRename) { $reasons += 'PendingFileRenameOperations set (files will be replaced at restart)' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
        $reasons += 'Windows Update requires a restart'
    }
    if (Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' 'SetupExecute') {
        $reasons += 'SetupExecute (chkdsk/Setup) pending'
    }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\ServerManager' ) {
        $rm = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\ServerManager' 'RebootPending'
        if ($rm -eq 1) { $reasons += 'Server Manager reports a pending restart' }
    }

    if ($reasons.Count -gt 0) {
        Add-Finding -Category 'System' -Id 'SYS-REBOOT-001' -Severity 'MEDIUM' `
            -Title 'Restart pending' `
            -Detail ($reasons -join '; ') `
            -Evidence ($reasons -join ' | ') `
            -Recommendation 'Perform the restart in a maintenance window so that updates/roles are applied cleanly.' | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-REBOOT-001' -Severity 'OK' `
            -Title 'No pending restart' | Out-Null
    }
}

function Test-WindowsUpdate {
    $lastInstall = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\Results\Install' 'LastSuccessTime'
    $lastDetect  = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\Results\Detect' 'LastSuccessTime'
    $wuServer    = Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'WUServer'
    $wuStatusSrv = Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'UseWUServer'

    $evidence = "Last installation: {0} | Last search: {1}" -f $(if ($lastInstall) { $lastInstall } else { 'unknown' }), $(if ($lastDetect) { $lastDetect } else { 'unknown' })
    if ($wuServer) { $evidence += " | WSUS: $wuServer" }

    $daysSince = $null
    if ($lastInstall) {
        try {
            $daysSince = [math]::Round(((Get-Date) - [datetime]$lastInstall).TotalDays, 0)
        } catch { }
    }

    if ($null -eq $daysSince) {
        Add-Finding -Category 'System' -Id 'SYS-WU-001' -Severity 'MEDIUM' `
            -Title 'Windows Update: last successful installation unknown' `
            -Detail $evidence `
            -Recommendation 'Run Windows Update manually and check the status (wuauclt /detectnow or UsoClient StartScan).' | Out-Null
    } elseif ($daysSince -gt 45) {
        Add-Finding -Category 'System' -Id 'SYS-WU-001' -Severity 'HIGH' `
            -Title ("Windows Update: no installation for {0} days" -f $daysSince) `
            -Detail $evidence `
            -Recommendation 'Check and install updates; on errors check WSUS reachability and the WU service.' `
            -FixCommands @('Get-WindowsUpdateLog', 'UsoClient StartScan', 'Get-Service wuauserv,bits,cryptsvc | Restart-Service') | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-WU-001' -Severity 'OK' `
            -Title ("Windows Update: last installation {0} days ago" -f $daysSince) `
            -Detail $evidence | Out-Null
    }

    # Ausstehende Updates suchen (kann laenger dauern)
    if (-not $script:CtxQuick) {
        try {
            Write-Log 'Windows Update: searching for pending updates ...' 'INFO'
            $session  = New-Object -ComObject Microsoft.Update.Session
            $searcher = $session.CreateUpdateSearcher()
            $searcher.Online = $false
            $res = $searcher.Search("IsInstalled=0 and Type='Software' and IsHidden=0")
            $count = @($res.Updates).Count
            $titles = @($res.Updates | Select-Object -First 15 | ForEach-Object { $_.Title })
            Save-Raw -Name 'WindowsUpdate_Pending' -Content (($titles -join "`r`n") + "`r`nGesamt: $count") -SubDir 'Commands' | Out-Null
            if ($count -gt 0) {
                Add-Finding -Category 'System' -Id 'SYS-WU-002' -Severity 'MEDIUM' `
                    -Title ("Windows Update: {0} pending updates" -f $count) `
                    -Detail (($titles -join '; ') | ForEach-Object { Trunc $_ 600 }) `
                    -Recommendation 'Install updates in the maintenance window (especially cumulative and .NET updates).' | Out-Null
            } else {
                Add-Finding -Category 'System' -Id 'SYS-WU-002' -Severity 'OK' `
                    -Title 'Windows Update: no pending updates' | Out-Null
            }
        } catch {
            Add-Finding -Category 'System' -Id 'SYS-WU-002' -Severity 'SKIPPED' `
                -Title 'Windows Update: search not possible' `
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
                -Title ("Drive {0}: {1} (not a hard disk - free space check skipped)" -f $o.DriveLetter, $o.DriveType) | Out-Null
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
                -Title ("Drive {0}: only {1} GB free ({2}%)" -f $v.DriveLetter, $freeGB, $freePct) `
                -Detail ("Total size {0} GB, file system {1}" -f $sizeGB, $v.FileSystem) `
                -Recommendation 'Free space immediately: Windows.old, WinSxS component store (DISM /StartComponentCleanup), TEMP, IIS logs, SQL backups/logs, shadow copies.' `
                -FixCommands @('Get-ChildItem C:\Windows.old -ErrorAction SilentlyContinue', 'Dism.exe /Online /Cleanup-Image /StartComponentCleanup', 'Get-ChildItem $env:TEMP -Recurse | Measure-Object -Property Length -Sum') | Out-Null
        } elseif ($freePct -lt 15) {
            Add-Finding -Category 'System' -Id ("SYS-DISK-{0}" -f $v.DriveLetter) -Severity 'HIGH' `
                -Title ("Drive {0}: only {1} GB free ({2}%)" -f $v.DriveLetter, $freeGB, $freePct) `
                -Recommendation 'Free up space or expand the volume before logs/backups/databases fill it.' | Out-Null
        } elseif ($freePct -lt 25) {
            Add-Finding -Category 'System' -Id ("SYS-DISK-{0}" -f $v.DriveLetter) -Severity 'LOW' `
                -Title ("Drive {0}: {1} GB free ({2}%)" -f $v.DriveLetter, $freeGB, $freePct) `
                -Recommendation 'Set up storage monitoring (thresholds/alerting).' | Out-Null
        } else {
            Add-Finding -Category 'System' -Id ("SYS-DISK-{0}" -f $v.DriveLetter) -Severity 'OK' `
                -Title ("Drive {0}: sufficient space ({1} GB free, {2}%)" -f $v.DriveLetter, $freeGB, $freePct) | Out-Null
        }
    }
    Save-Raw -Name 'DiskSpace' -Content ($lines -join "`r`n") -SubDir 'Commands' | Out-Null
}

function Test-Pagefile {
    $cs = Get-CimInstance Win32_ComputerSystem
    if ($cs.AutomaticManagedPagefile) {
        Add-Finding -Category 'System' -Id 'SYS-PAGE-001' -Severity 'INFO' `
            -Title 'Virtual memory is managed automatically' `
            -Detail ("RAM gesamt: {0} GB" -f $script:Ctx.TotalRAM_GB) `
            -Recommendation 'On SQL servers/RDS hosts size the pagefile manually (recommended: RAM size or fixed size) and ensure dump capability.' | Out-Null
    } else {
        $pf = @(Get-CimInstance Win32_PageFileSetting -ErrorAction SilentlyContinue)
        $desc = ($pf | ForEach-Object { "{0} (Init {1} MB / Max {2} MB)" -f $_.Name, $_.InitialSize, $_.MaximumSize }) -join '; '
        $maxMB = ($pf | Measure-Object -Property MaximumSize -Maximum).Maximum
        if ($pf.Count -eq 0) {
            Add-Finding -Category 'System' -Id 'SYS-PAGE-001' -Severity 'HIGH' `
                -Title 'No virtual memory configured' `
                -Recommendation 'Without a pagefile complete memory dumps cannot be created and applications may crash.' | Out-Null
        } elseif ($maxMB -lt 4096) {
            Add-Finding -Category 'System' -Id 'SYS-PAGE-001' -Severity 'MEDIUM' `
                -Title ("Virtual memory small: {0}" -f $desc) `
                -Recommendation 'For bluescreen analysis a pagefile >= 800 MB (better system-managed) is required.' | Out-Null
        } else {
            Add-Finding -Category 'System' -Id 'SYS-PAGE-001' -Severity 'OK' `
                -Title ("Virtual memory configured: {0}" -f $desc) | Out-Null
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
            -Title ("Memory low: {0} GB of {1} GB free ({2}%)" -f $freeGB, $totalGB, $freePct) `
            -Evidence ("Top-Prozesse: {0}" -f ($top -join '; ')) `
            -Recommendation 'Identify memory hogs, add RAM or distribute services. On SQL Server check MaxServerMemory.' | Out-Null
    } elseif ($freePct -lt 12) {
        Add-Finding -Category 'System' -Id 'SYS-RAM-001' -Severity 'LOW' `
            -Title ("Memory moderately used: {0} GB free ({1}%)" -f $freeGB, $freePct) `
            -Evidence ("Top-Prozesse: {0}" -f ($top -join '; ')) `
            -Recommendation 'Monitor usage (RAM pressure can cause SQL/RDS problems).' | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-RAM-001' -Severity 'OK' `
            -Title ("Memory OK: {0} GB of {1} GB free ({2}%)" -f $freeGB, $totalGB, $freePct) | Out-Null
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
            -Title 'Power plan "Balanced" active' `
            -Detail $scheme `
            -Recommendation 'Use the high performance plan for servers/RDS/SQL (avoid CPU throttling).' `
            -FixCommands @('powercfg.exe /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c') | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-POWER-001' -Severity 'OK' `
            -Title ("Power plan: {0}" -f $scheme) | Out-Null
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
            -Title 'Time synchronization: status cannot be queried' `
            -Detail (Trunc $status.Error 300) `
            -Recommendation 'Check the Windows Time service: Get-Service W32Time; run w32tm /query /status manually.' | Out-Null
        return
    }

    if ($src -eq 'NoSync') {
        Add-Finding -Category 'System' -Id 'SYS-TIME-001' -Severity 'HIGH' `
            -Title 'No time source configured (Type: NoSync)' `
            -Evidence (Trunc $status.Output 400) `
            -Recommendation 'Configure a time source. Deviations > 5 min break Kerberos/RDP/logons.' `
            -FixCommands @('w32tm.exe /config /syncfromflags:domhier /update', 'Restart-Service W32Time', 'w32tm.exe /resync /force') | Out-Null
    } elseif ($src -eq 'NTP' -and $script:Ctx.IsDomainController) {
        Add-Finding -Category 'System' -Id 'SYS-TIME-002' -Severity 'INFO' `
            -Title 'Time synchronization: external NTP source (PDC emulator?)' `
            -Evidence ("Type: {0} | Letzte Sync: {1}" -f $src, $lastSync) `
            -Recommendation 'Only the PDC emulator should use NTP (external), all other DCs/clients NT5DS.' | Out-Null
    } elseif ($src -eq 'NT5DS' -and $script:Ctx.IsDomainController -and -not $script:CtxQuick) {
        Add-Finding -Category 'System' -Id 'SYS-TIME-002' -Severity 'INFO' `
            -Title 'Time synchronization: NT5DS (domain hierarchy)' `
            -Evidence ("Letzte Sync: {0}" -f $lastSync) | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-TIME-001' -Severity 'OK' `
            -Title ("Time synchronization active (Type: {0})" -f $src) `
            -Evidence ("Letzte Sync: {0}" -f $lastSync) | Out-Null
    }

    # Zeitabweichung gegen DC/Quelle pruefen
    if ($script:Ctx.PartOfDomain -and -not $script:CtxQuick) {
        $strip = Invoke-Native -FilePath 'w32tm.exe' -Arguments @('/stripchart','/computer:time.windows.com','/samples:2','/dataonly') -TimeoutSec 25
        if ($strip.Output -match 'error') {
            Add-Finding -Category 'System' -Id 'SYS-TIME-003' -Severity 'LOW' `
                -Title 'Time sync with external source not possible (informational only)' `
                -Detail (Trunc $strip.Output 300) | Out-Null
        }
    }
}

function Test-WindowsActivation {
    try {
        $prod = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND ApplicationId='55c92734-d682-4d71-983e-d6ec3f16059f'" -ErrorAction Stop |
            Where-Object { $_.Name -like '*Windows*' } | Select-Object -First 1
        if (-not $prod) {
            Add-Finding -Category 'System' -Id 'SYS-ACT-001' -Severity 'SKIPPED' -Title 'Windows activation: product information not found' | Out-Null
            return
        }
        $statusMap = @{ '0'='Not licensed'; '1'='Licensed'; '2'='OOB-Graezeit'; '3'='OOT (Timebased)'; '4'='Not genuine'; '5'='Benachrichtigung'; '6'='Erweiterte Graezeit' }
        $st = [string]$prod.LicenseStatus
        $stName = $statusMap[$st]
        if (-not $stName) { $stName = $st }
        if ($st -eq '1') {
            Add-Finding -Category 'System' -Id 'SYS-ACT-001' -Severity 'OK' `
                -Title ("Windows licensed: {0}" -f $prod.Name) `
                -Evidence ("License status: {0}" -f $stName) | Out-Null
        } else {
            Add-Finding -Category 'System' -Id 'SYS-ACT-001' -Severity 'HIGH' `
                -Title ("Windows activation: {0}" -f $stName) `
                -Detail ("Edition: {0}" -f $prod.Name) `
                -Recommendation 'Check activation (KMS/MAK), check the DNS record for KMS (_vlmcs._tcp).' `
                -FixCommands @('cscript.exe //nologo %SystemRoot%\System32\slmgr.vbs /dlv', 'cscript.exe //nologo %SystemRoot%\System32\slmgr.vbs /ato') | Out-Null
        }
    } catch {
        Add-Finding -Category 'System' -Id 'SYS-ACT-001' -Severity 'SKIPPED' -Title 'Windows activation could not be checked' -Detail $_.Exception.Message | Out-Null
    }
}

function Test-RolesAndFeatures {
    if (-not (Get-CommandSafe 'Get-WindowsFeature')) {
        Add-Finding -Category 'System' -Id 'SYS-ROLE-001' -Severity 'SKIPPED' `
            -Title 'Roles/features: ServerManager module not available' `
            -Detail 'Get-WindowsFeature is missing (no server or RSAT not installed).' | Out-Null
        return
    }
    try {
        $installed = @(Get-WindowsFeature -ErrorAction Stop | Where-Object { $_.InstallState -eq 'Installed' -and $_.FeatureType -in @('Role','Role Service','Feature') })
        $names = $installed | ForEach-Object { $_.Name }
        Save-Raw -Name 'WindowsFeatures_Installed' -Content ($installed | ForEach-Object { "{0} | {1}" -f $_.Name, $_.DisplayName } | Out-String) -SubDir 'Commands' | Out-Null

        Add-Finding -Category 'System' -Id 'SYS-ROLE-001' -Severity 'INFO' `
            -Title ("Installed roles/features: {0}" -f $installed.Count) `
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
                    -Title ("Role installed: {0}" -f $interesting[$k]) | Out-Null
            }
        }
    } catch {
        Add-Finding -Category 'System' -Id 'SYS-ROLE-001' -Severity 'SKIPPED' -Title 'Roles/features could not be queried' -Detail $_.Exception.Message | Out-Null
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
        Add-Finding -Category 'System' -Id 'SYS-NET-001' -Severity 'LOW' -Title '..NET Framework not found (registry)' | Out-Null
        return
    }
    $v4 = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' 'Release' 0
    if ($v4 -ge 533320) {
        Add-Finding -Category 'System' -Id 'SYS-NET-001' -Severity 'OK' `
            -Title (".NET Framework installed (Release {0})" -f $v4) `
            -Evidence ($info -join ' | ') | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-NET-001' -Severity 'LOW' `
            -Title (".NET Framework 4.x outdated (Release {0})" -f $v4) `
            -Evidence ($info -join ' | ') `
            -Recommendation 'Install the latest .NET Framework 4.8.x (requirement for many products including SAP Business One).' | Out-Null
    }
}

function Test-CrashDumps {
    $memDump = Join-Path $env:SystemRoot 'MEMORY.DMP'
    $miniDir = Join-Path $env:SystemRoot 'Minidump'
    $evidence = @()
    if (Test-Path $memDump) {
        $item = Get-Item $memDump
        $evidence += ("MEMORY.DMP: {0} MB, modified {1}" -f [math]::Round($item.Length / 1MB, 1), $item.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))
    }
    $miniCount = 0
    if (Test-Path $miniDir) {
        $minis = @(Get-ChildItem $miniDir -Filter *.dmp -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
        $miniCount = $minis.Count
        if ($miniCount -gt 0) {
            $evidence += ("Minidumps: {0}, newest {1}" -f $miniCount, $minis[0].LastWriteTime.ToString('yyyy-MM-dd HH:mm'))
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
            -Title ("Memory dumps present: {0} crash dump(s) in the last {1} days" -f $recent.Count, $script:CtxEventDays) `
            -Evidence ($evidence -join ' | ') `
            -Recommendation 'Analyze bluescreen/crash (WinDbg: !analyze -v), check drivers and updates.' | Out-Null
    } elseif ($evidence.Count -gt 0) {
        Add-Finding -Category 'System' -Id 'SYS-DUMP-001' -Severity 'INFO' `
            -Title 'Older memory dumps present (no recent ones)' `
            -Evidence ($evidence -join ' | ') | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-DUMP-001' -Severity 'OK' `
            -Title 'No crash memory dumps present' | Out-Null
    }
}

function Test-Environment {
    $pathMachine = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' 'Path' ''
    $pathUser = Get-RegValue 'HKCU:\Environment' 'Path' ''
    $pathLen = $pathMachine.Length + $pathUser.Length
    if ($pathLen -gt 2048) {
        Add-Finding -Category 'System' -Id 'SYS-ENV-001' -Severity 'LOW' `
            -Title ("PATH environment variable very long ({0} characters)" -f $pathLen) `
            -Recommendation 'Clean up PATH - overly long PATH variables can break installations and services.' | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-ENV-001' -Severity 'OK' `
            -Title ("PATH length normal ({0} characters)" -f $pathLen) | Out-Null
    }
    $longPath = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled' 0
    $tempSys = $env:TEMP
    Add-Finding -Category 'System' -Id 'SYS-ENV-002' -Severity 'INFO' `
        -Title ("LongPathsEnabled: {0} | System temp: {1}" -f $longPath, $tempSys) | Out-Null
}

function Test-Iis {
    $svc = Get-Service -Name 'W3SVC' -ErrorAction SilentlyContinue
    if (-not $svc) {
        Add-Finding -Category 'System' -Id 'SYS-IIS-001' -Severity 'SKIPPED' `
            -Title 'IIS not installed (W3SVC missing) - web checks skipped' | Out-Null
        return
    }
    if ($svc.Status -ne 'Running') {
        Add-Finding -Category 'System' -Id 'SYS-IIS-002' -Severity 'HIGH' `
            -Title ("IIS web service (W3SVC) is not running (status: {0})" -f $svc.Status) `
            -Recommendation 'Start the service and check the cause in the event log (W3SVC/System).' `
            -FixCommands @('Start-Service W3SVC') | Out-Null
    } else {
        Add-Finding -Category 'System' -Id 'SYS-IIS-002' -Severity 'OK' -Title 'IIS web service (W3SVC) is running' | Out-Null
    }

    try {
        if (-not (Get-Module -ListAvailable -Name WebAdministration)) {
            Add-Finding -Category 'System' -Id 'SYS-IIS-003' -Severity 'SKIPPED' -Title 'IIS management modules not available (WebAdministration missing)' | Out-Null
            return
        }
        Import-Module WebAdministration -ErrorAction Stop
        $sites = @(Get-Website -ErrorAction Stop)
        $lines = @()
        foreach ($s in $sites) {
            $lines += ("Site: {0} | Status: {1} | Bindings: {2} | Physikalisch: {3}" -f $s.Name, $s.State, (($s.Bindings.Collection | ForEach-Object { $_.Protocol + ' ' + $_.BindingInformation }) -join '; '), $s.PhysicalPath)
            if ($s.State -ne 'Started') {
                Add-Finding -Category 'System' -Id ("SYS-IIS-SITE-{0}" -f ($s.Name -replace '\s','_')) -Severity 'MEDIUM' `
                    -Title ("IIS website not started: {0}" -f $s.Name) `
                    -Detail ("Status: {0}" -f $s.State) `
                    -Recommendation 'Start the website; check bindings/ports/certificates.' `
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
                    -Title ("IIS application pool stopped: {0}" -f ($p -replace '.*AppPool: ','' -replace ' \| State.*','')) `
                    -Recommendation 'Start the app pool and check the "Application"/WAS event log (often failing worker processes).' | Out-Null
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
                            -Title ("IIS HTTPS certificate expires in {0} days: {1}" -f [int]((New-TimeSpan -Start (Get-Date) -End $cert.NotAfter).Days), $cert.Subject) `
                            -Evidence ("Thumbprint: {0} | Gueltig bis: {1}" -f $cert.Thumbprint, $cert.NotAfter.ToString('yyyy-MM-dd')) `
                            -Recommendation 'Renew the certificate and update the binding before HTTPS connections are rejected.' | Out-Null
                    }
                }
            }
        } catch { }
    } catch {
        Add-Finding -Category 'System' -Id 'SYS-IIS-003' -Severity 'SKIPPED' -Title 'IIS details could not be queried' -Detail $_.Exception.Message | Out-Null
    }
}

function Invoke-SystemChecks {
    Invoke-Check -Category 'System' -Name 'Betriebssystem & Uptime' -Script { Test-OsUptime }
    Invoke-Check -Category 'System' -Name 'Pending Restart' -Script { Test-PendingReboot }
    Invoke-Check -Category 'System' -Name 'Windows Update' -Script { Test-WindowsUpdate }
    Invoke-Check -Category 'System' -Name 'Datentraeger-Freiplatz' -Script { Test-DiskSpace }
    Invoke-Check -Category 'System' -Name 'Auslagerungsdatei' -Script { Test-Pagefile }
    Invoke-Check -Category 'System' -Name 'Arbeitsspeicher' -Script { Test-Memory }
    Invoke-Check -Category 'System' -Name 'Energiesparplan' -Script { Test-PowerPlan }
    Invoke-Check -Category 'System' -Name 'Zeitsynchronisation' -Script { Test-TimeSync }
    Invoke-Check -Category 'System' -Name 'Windows-Aktivierung' -Script { Test-WindowsActivation }
    Invoke-Check -Category 'System' -Name 'Rollen & Features' -Script { Test-RolesAndFeatures }
    Invoke-Check -Category 'System' -Name 'NET Framework' -Script { Test-DotNet }
    Invoke-Check -Category 'System' -Name 'Crash Memory Dumps' -Script { Test-CrashDumps }
    Invoke-Check -Category 'System' -Name 'Umgebung (PATH/Temp)' -Script { Test-Environment }
    Invoke-Check -Category 'System' -Name 'IIS / Webserver' -Script { Test-Iis }
}
