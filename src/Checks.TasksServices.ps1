# ============================================================================
#  LuxLens - Checks.TasksServices.ps1
#  Dienste- und geplante Aufgaben-Gesundheit
# ============================================================================

function Test-AutomaticServices {
    $skipNames = @('MapsBroker','lfsvc','WbioSrvc','wisvc','WpcMonSvc','RetailDemo','SharedAccess','SCardSvr','ScDeviceEnum','SCPolicySvc','TlntSvr','AJRouter','RemoteRegistry')
    try {
        $services = @(Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object { $_.StartMode -eq 'Auto' })
    } catch {
        Add-Finding -Category 'Services' -Id 'SVC-000' -Severity 'SKIPPED' -Title 'Services cannot be queried' -Detail $_.Exception.Message | Out-Null
        return
    }

    $stopped = @($services | Where-Object { $_.State -ne 'Running' -and $skipNames -notcontains $_.Name })
    $rows = @($services | ForEach-Object { "{0} | {1} | {2} | {3}" -f $_.Name, $_.State, $_.StartMode, $_.DisplayName })
    Save-Raw -Name 'Services_Autostart' -Content ($rows -join "`r`n") -SubDir 'Commands' | Out-Null

    if ($stopped.Count -eq 0) {
        Add-Finding -Category 'Services' -Id 'SVC-001' -Severity 'OK' `
            -Title ("Alle {0} Autostart Services laufen" -f $services.Count) | Out-Null
        return
    }

    # Kritische Dienste priorisieren
    $criticalNames = @('MpsSvc','WinDefend','EventLog','LanmanServer','LanmanWorkstation','Dnscache','Dhcp','W32Time','Netlogon','NTDS','KDC','DNS','DFSR','MSSQLSERVER','W3SVC','TermService','UmRdpService','SQLBrowser')
    $critStopped = @($stopped | Where-Object { $criticalNames -contains $_.Name -or $_.Name -like 'MSSQL$*' -or $_.Name -like 'SQLAgent$*' -or $_.DisplayName -match 'SAP|Business One|B1i' })

    foreach ($s in $critStopped) {
        $sev = 'HIGH'
        if ($s.Name -in @('NTDS','Netlogon','DNS','MSSQLSERVER') -or $s.DisplayName -match 'SAP Business One') { $sev = 'CRITICAL' }
        Add-Finding -Category 'Services' -Id ("SVC-CRIT-{0}" -f ($s.Name -replace '\W','_')) -Severity $sev `
            -Title ("Wichtiger Dienst gestoppt (Autostart): {0} ({1})" -f $s.DisplayName, $s.Name) `
            -Detail ("State: {0} | PathName: {1}" -f $s.State, $s.PathName) `
            -Recommendation 'Start the service and clarify the reason for the stop (check event log 7031/7034/7000).' `
            -FixCommands @(("Start-Service -Name '{0}'" -f $s.Name)) | Out-Null
    }

    $otherStopped = @($stopped | Where-Object { $critStopped -notcontains $_ })
    if ($otherStopped.Count -gt 0) {
        Add-Finding -Category 'Services' -Id 'SVC-002' -Severity 'LOW' `
            -Title ("Further stopped autostart services: {0}" -f $otherStopped.Count) `
            -Detail (Trunc (($otherStopped | Select-Object -First 12 | ForEach-Object { "{0} ({1})" -f $_.DisplayName, $_.Name }) -join '; ') 800) `
            -Recommendation 'Check whether the services are needed - otherwise set startup type to Manual/Disabled.' | Out-Null
    }
}

function Test-ServicesWithUserAccounts {
    try {
        $services = @(Get-CimInstance Win32_Service -ErrorAction Stop | Where-Object {
            $_.StartName -and $_.StartName -notmatch 'LocalSystem|NT AUTHORITY|NetworkService|LocalService|NT SERVICE|LocalSystem|virtual account' -and $_.State -eq 'Running'
        })
    } catch { return }

    if ($services.Count -eq 0) {
        Add-Finding -Category 'Services' -Id 'SVC-ACCT-000' -Severity 'OK' `
            -Title 'No services run under custom accounts' | Out-Null
        return
    }
    $detail = ($services | ForEach-Object { "{0} -> {1}" -f $_.Name, $_.StartName }) -join '; '
    Save-Raw -Name 'Services_UserAccounts' -Content $detail -SubDir 'Commands' | Out-Null
    Add-Finding -Category 'Services' -Id 'SVC-ACCT-001' -Severity 'LOW' `
        -Title ("Services running under user accounts: {0}" -f $services.Count) `
        -Detail (Trunc $detail 700) `
        -Recommendation 'Document service accounts: check password expiry/password changes (expired passwords stop services).' | Out-Null
}

function Test-ScheduledTasks {
    if (-not (Get-CommandSafe 'Get-ScheduledTask')) {
        Add-Finding -Category 'Tasks' -Id 'TASK-000' -Severity 'SKIPPED' -Title 'ScheduledTasks module not available' | Out-Null
        return
    }
    try {
        $tasks = @(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.State -ne 'Disabled' })
    } catch {
        Add-Finding -Category 'Tasks' -Id 'TASK-000' -Severity 'SKIPPED' -Title 'Scheduled tasks cannot be queried' -Detail $_.Exception.Message | Out-Null
        return
    }

    $failed = @()
    foreach ($t in $tasks) {
        $info = $t | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue
        if ($info -and $info.LastTaskResult -ne 0 -and $info.LastTaskResult -ne 267009 -and $info.LastRunTime -gt (Get-Date).AddDays(-1 * $script:CtxEventDays)) {
            $failed += [pscustomobject]@{
                Name = $t.TaskName; Path = $t.TaskPath
                Result = ('0x{0:X}' -f $info.LastTaskResult)
                LastRun = $info.LastRunTime.ToString('yyyy-MM-dd HH:mm')
            }
        }
    }

    if ($failed.Count -eq 0) {
        Add-Finding -Category 'Tasks' -Id 'TASK-001' -Severity 'OK' `
            -Title ("Scheduled Tasks OK ({0} aktiv, keine Fehler in den letzten {1} Tagen)" -f $tasks.Count, $script:CtxEventDays) | Out-Null
        return
    }

    $detail = ($failed | ForEach-Object { "{0}{1} | Letztes Ergebnis: {2} | {3}" -f $_.Path, $_.Name, $_.Result, $_.LastRun }) -join "`n"
    Save-Raw -Name 'ScheduledTasks_Failed' -Content $detail -SubDir 'Commands' | Out-Null

    $sev = if ($failed.Count -gt 5) { 'MEDIUM' } else { 'LOW' }
    Add-Finding -Category 'Tasks' -Id 'TASK-001' -Severity $sev `
        -Title ("Failed scheduled tasks: {0}" -f $failed.Count) `
        -Detail (Trunc $detail 800) `
        -Recommendation 'Check tasks (often backup/maintenance tasks with expired passwords or missing paths). Look up the error code.' | Out-Null
}

function Test-WinRM {
    $svc = Get-Service -Name 'WinRM' -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -eq 'Running') {
        Add-Finding -Category 'Services' -Id 'SVC-WINRM' -Severity 'INFO' `
            -Title 'WinRM service active (remote management possible)' `
            -Recommendation 'Keep WinRM enabled only in trusted networks (check HTTPS/TrustedHosts).' | Out-Null
    } else {
        Add-Finding -Category 'Services' -Id 'SVC-WINRM' -Severity 'INFO' `
            -Title 'WinRM service not active' | Out-Null
    }
}

function Invoke-TasksServicesChecks {
    Invoke-Check -Category 'Services' -Name 'Autostart Services' -Script { Test-AutomaticServices }
    Invoke-Check -Category 'Services' -Name 'Service Accounts' -Script { Test-ServicesWithUserAccounts }
    Invoke-Check -Category 'Tasks' -Name 'Scheduled Tasks' -Script { Test-ScheduledTasks }
    Invoke-Check -Category 'Services' -Name 'WinRM' -Script { Test-WinRM }
}
