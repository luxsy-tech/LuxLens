# ============================================================================
#  LuxLens - Performance.ps1
#  Liest und setzt Windows-Performance-Settingen (GUI-Reiter "Performance")
# ============================================================================

function Get-PerformanceState {
    $state = [ordered]@{}

    # --- Power Plan ---
    $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/getactivescheme') -TimeoutSec 20
    if ($r.Output -match '([0-9a-fA-F\-]{36})\s*\((.+?)\)') {
        $state['Power Plan'] = $Matches[2].Trim()          # deutsche Ausgabe: GUID (Name)
    } elseif ($r.Output -match ':\s*(.+?)\s*\(([0-9a-fA-F\-]{36})\)') {
        $state['Power Plan'] = $Matches[1].Trim()          # englische Ausgabe: Name (GUID)
    } else {
        $state['Power Plan'] = (Trunc $r.Output 60)
    }

    # --- Visual Effects ---
    $shadow = Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ListviewShadow' 1
    $anim   = Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations' 1
    $state['Visual Effects'] = if ($shadow -eq 0 -and $anim -eq 0) { 'Optimized for performance' } else { 'Standard (visual effects)' }

    # --- Processor Scheduling ---
    $wps = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' 'Win32PrioritySeparation' 2
    $state['Processor Scheduling'] = switch ([int]$wps) {
        38 { 'Programs bevorzugt' }
        24 { 'Backgrounddienste bevorzugt' }
        2  { 'Windows default' }
        default { ("Unknown (value {0})" -f $wps) }
    }

    # --- Virtual Memory (Pagefile) ---
    try {
        $auto = (Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).AutomaticManagedPagefile
        $state['Virtual Memory (Pagefile)'] = if ($auto) { 'Automatic verwaltet' } else { 'Manual konfiguriert' }
    } catch {
        $state['Virtual Memory (Pagefile)'] = 'unknown'
    }

    # --- Hibernation ---
    $hiberEnabled = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled' 1
    $hiberFile = Test-Path -Path (Join-Path $env:SystemRoot 'hiberfil.sys')
    $state['Hibernation'] = if ($hiberEnabled -eq 1 -and $hiberFile) { 'Active' } else { 'Disabled' }

    # --- Quickstart ---
    $fast = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' 1
    $state['Fast Startup'] = if ($fast -eq 1 -and $hiberEnabled -eq 1) { 'Active' } else { 'Disabled' }

    # --- Dienste ---
    foreach ($svcName in @('SysMain', 'WSearch')) {
        $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
        $label = if ($svcName -eq 'SysMain') { 'SysMain (Superfetch)' } else { 'Windows Search (Indexer)' }
        if ($svc) {
            $state[$label] = ("{0} (Start: {1})" -f $svc.Status, $svc.StartType)
        } else {
            $state[$label] = 'not installed'
        }
    }

    # --- TCP Auto-Tuning ---
    $tcp = Invoke-Native -FilePath 'netsh.exe' -Arguments @('int', 'tcp', 'show', 'global') -TimeoutSec 20
    if ($tcp.Output -match '(?i)(empfangsfenster|auto[- ]?tuning|abstimmungsgrad)[^:]*:\s*(\S+)') {
        $state['TCP Auto-Tuning'] = $Matches[2]
    } else {
        $state['TCP Auto-Tuning'] = 'unknown'
    }

    return $state
}

function Set-PerformancePowerPlan {
    param([ValidateSet('Balanced', 'High', 'Ultimate')][string]$Plan)
    $guids = @{
        'Balanced' = '381b4222-f694-41f0-9685-ff5bb260df2e'
        'High'     = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
        'Ultimate' = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
    }
    $guid = $guids[$Plan]
    $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/setactive', $guid) -TimeoutSec 30
    if ($r.ExitCode -ne 0) {
        # Ultimate ist auf vielen Systemen ausgeblendet - Plan duplizieren und aktivieren
        $dup = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/duplicatescheme', $guid) -TimeoutSec 30
        $newGuid = $null
        if ($dup.Output -match '([0-9a-fA-F\-]{36})') {
            foreach ($m in [regex]::Matches($dup.Output, '[0-9a-fA-F\-]{36}')) {
                if ($m.Value -ne $guid) { $newGuid = $m.Value }
            }
        }
        if ($newGuid) {
            $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/setactive', $newGuid) -TimeoutSec 30
        }
        if ($r.ExitCode -ne 0) {
            throw ("Power Plan konnte nicht gesetzt werden: {0}" -f (Trunc ($r.Output + ' ' + $r.Error) 200))
        }
    }
    return ("Power plan active: {0}" -f (Trunc (Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/getactivescheme') -TimeoutSec 20).Output 80))
}

function Set-PerformanceVisualFx {
    param([ValidateSet('Performance', 'Appearance')][string]$Mode)
    $adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    $ve  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'
    $wm  = 'HKCU:\Control Panel\Desktop\WindowMetrics'
    $dw  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\DWM'

    if ($Mode -eq 'Performance') {
        Set-PerfRegValue -Path $ve -Name VisualFXSetting -Value 2
        Set-PerfRegValue -Path $adv -Name ListviewShadow -Value 0
        Set-PerfRegValue -Path $adv -Name ListviewAlphaSelect -Value 0
        Set-PerfRegValue -Path $adv -Name TaskbarAnimations -Value 0
        Set-PerfRegValue -Path $adv -Name IconsOnly -Value 1
        Set-PerfRegValue -Path $wm -Name MinAnimate -Value 0 -Type String
        Set-PerfRegValue -Path $dw -Name EnableAeroPeek -Value 0
        return 'Visual effects optimized for "best performance" (fully effective after sign-out/restart).'
    } else {
        Set-PerfRegValue -Path $ve -Name VisualFXSetting -Value 1
        Set-PerfRegValue -Path $adv -Name ListviewShadow -Value 1
        Set-PerfRegValue -Path $adv -Name ListviewAlphaSelect -Value 1
        Set-PerfRegValue -Path $adv -Name TaskbarAnimations -Value 1
        Set-PerfRegValue -Path $adv -Name IconsOnly -Value 0
        Set-PerfRegValue -Path $wm -Name MinAnimate -Value 1 -Type String
        Set-PerfRegValue -Path $dw -Name EnableAeroPeek -Value 1
        return 'Visual effects set to standard (best appearance).'
    }
}

function Set-PerformancePriority {
    param([ValidateSet('Programs', 'Background')][string]$Mode)
    $value = if ($Mode -eq 'Programs') { 38 } else { 24 }
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' -Name 'Win32PrioritySeparation' -Value $value -Type DWord
    $label = if ($Mode -eq 'Programs') { 'Programs bevorzugt' } else { 'Backgrounddienste bevorzugt' }
    return ("Processor scheduling: {0} (fully effective after restart)." -f $label)
}

function Set-PerformancePagefile {
    param([ValidateSet('On', 'Off')][string]$Mode)
    $cs = Get-CimInstance Win32_ComputerSystem
    Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = ($Mode -eq 'On') }
    return ("Virtual memory (pagefile) is now {0} (takes effect after restart)." -f $(if ($Mode -eq 'On') { 'managed automatically' } else { 'managed manually' }))
}

function Set-PerformanceHibernation {
    param([ValidateSet('On', 'Off')][string]$Mode)
    $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/hibernate', $Mode.ToLower()) -TimeoutSec 30
    if ($r.ExitCode -ne 0) { throw ("powercfg /hibernate schlug fehl: {0}" -f (Trunc ($r.Output + $r.Error) 200)) }
    if ($Mode -eq 'Off') {
        return 'Hibernation disabled (hiberfil.sys is removed - often frees several GB). Fast startup is disabled as well.'
    }
    return 'Hibernation enabled (fast startup can be used again).'
}

function Set-PerformanceFastStartup {
    param([ValidateSet('On', 'Off')][string]$Mode)
    $value = if ($Mode -eq 'On') { 1 } else { 0 }
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled' -Value $value -Type DWord
    return ("Fast Startup {0} (takes effect after restart)." -f $(if ($Mode -eq 'On') { 'enabled' } else { 'disabled' }))
}

function Set-PerformanceService {
    param(
        [ValidateSet('SysMain', 'WSearch')][string]$Service,
        [ValidateSet('On', 'Off')][string]$Mode
    )
    $svc = Get-Service -Name $Service -ErrorAction Stop
    if ($Mode -eq 'On') {
        Set-Service -Name $Service -StartupType Automatic
        Start-Service -Name $Service
        return ("Service {0} started (automatic start)." -f $Service)
    } else {
        Stop-Service -Name $Service -Force
        Set-Service -Name $Service -StartupType Manual
        return ("Service {0} stopped (manual start)." -f $Service)
    }
}

function Set-PerformanceTcpTuning {
    $r = Invoke-Native -FilePath 'netsh.exe' -Arguments @('int', 'tcp', 'set', 'global', 'autotuninglevel=normal') -TimeoutSec 20
    if ($r.ExitCode -ne 0) { throw ("netsh schlug fehl: {0}" -f (Trunc ($r.Output + $r.Error) 200)) }
    return 'TCP receive window auto-tuning set to "normal".'
}

function Set-PerformanceRecommended {
    # Empfohlenes Paket fuer Server/Performance-Zwecke
    $messages = @()
    $messages += Set-PerformancePowerPlan -Plan 'High'
    $messages += Set-PerformanceVisualFx -Mode 'Performance'
    $messages += Set-PerformancePriority -Mode 'Programs'
    $messages += Set-PerformanceHibernation -Mode 'Off'
    return ($messages -join "`n")
}

function Set-PerfRegValue {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Name, $Value, [string]$Type = 'DWord')
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type $Type -Force
}

function Get-PerformanceRawValues {
    # Exakte Werte fuer ein wiederherstellbares Backup
    $values = [ordered]@{}

    # Activeer Power Plan (GUID + Name)
    $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/getactivescheme') -TimeoutSec 20
    $guid = $null; $name = $null
    if ($r.Output -match '([0-9a-fA-F\-]{36})\s*\((.+?)\)') {
        $guid = $Matches[1]; $name = $Matches[2].Trim()
    } elseif ($r.Output -match '([0-9a-fA-F\-]{36})') {
        $guid = $Matches[1]
    }
    $values['PowerPlanGuid'] = $guid
    $values['PowerPlanName'] = $name

    # Registry-Werte
    $values['Registry'] = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'; Name = 'VisualFXSetting'; Type = 'DWord'; Value = (Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' 'VisualFXSetting' $null) },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'ListviewShadow'; Type = 'DWord'; Value = (Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ListviewShadow' $null) },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'ListviewAlphaSelect'; Type = 'DWord'; Value = (Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ListviewAlphaSelect' $null) },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarAnimations'; Type = 'DWord'; Value = (Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations' $null) },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'IconsOnly'; Type = 'DWord'; Value = (Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'IconsOnly' $null) },
        @{ Path = 'HKCU:\Control Panel\Desktop\WindowMetrics'; Name = 'MinAnimate'; Type = 'String'; Value = (Get-RegValue 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' $null) },
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\DWM'; Name = 'EnableAeroPeek'; Type = 'DWord'; Value = (Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\DWM' 'EnableAeroPeek' $null) },
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl'; Name = 'Win32PrioritySeparation'; Type = 'DWord'; Value = (Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' 'Win32PrioritySeparation' $null) },
        @{ Path = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'; Name = 'HiberbootEnabled'; Type = 'DWord'; Value = (Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' $null) }
    )

    # Hibernation / Virtual Memory (Pagefile) / TCP (effektiver Zustand inkl. hiberfil.sys)
    $hiberEnabled = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled' 1
    $hiberFile = Test-Path -Path (Join-Path $env:SystemRoot 'hiberfil.sys')
    $values['Hibernation'] = if ([int]$hiberEnabled -eq 1 -and $hiberFile) { 'On' } else { 'Off' }
    try {
        $values['PagefileAuto'] = [bool](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).AutomaticManagedPagefile
    } catch {
        $values['PagefileAuto'] = $null
    }
    $tcp = Invoke-Native -FilePath 'netsh.exe' -Arguments @('int', 'tcp', 'show', 'global') -TimeoutSec 20
    if ($tcp.Output -match '(?i)(empfangsfenster|auto[- ]?tuning|abstimmungsgrad)[^:]*:\s*(\S+)') {
        $values['TcpAutotuning'] = $Matches[2]
    } else {
        $values['TcpAutotuning'] = $null
    }

    # Dienste
    $services = @()
    foreach ($svcName in @('SysMain', 'WSearch')) {
        $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
        if ($svc) {
            $services += @{ Name = $svcName; StartupType = [string]$svc.StartType; Status = [string]$svc.Status }
        }
    }
    $values['Services'] = $services

    return $values
}

function New-PerformanceBackup {
    param(
        [Parameter(Mandatory)][string]$BackupRoot,
        [string]$Reason = 'manual',
        [switch]$Quiet
    )
    if (-not $BackupRoot) { throw 'No backup target given.' }
    if (-not (Test-Path -LiteralPath $BackupRoot)) {
        New-Item -ItemType Directory -Path $BackupRoot -Force | Out-Null
    }
    $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $dir = Join-Path $BackupRoot ("Backup_" + $stamp)
    New-Item -ItemType Directory -Path $dir -Force | Out-Null

    $values = Get-PerformanceRawValues
    $meta = [ordered]@{
        Created  = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        Reason   = $Reason
        Computer = $env:COMPUTERNAME
        User     = "$env:USERDOMAIN\$env:USERNAME"
        Values   = $values
    }
    Set-Content -LiteralPath (Join-Path $dir 'settings.json') -Value (ConvertTo-Json $meta -Depth 6) -Encoding UTF8

    # Power Plan als .pow exportieren (inkl. aller Unterschemata)
    if ($values['PowerPlanGuid']) {
        $powPath = Join-Path $dir 'powerplan.pow'
        Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/export', ('"{0}"' -f $powPath), $values['PowerPlanGuid']) -TimeoutSec 30 | Out-Null
    }

    # Wiederherstellungsskript fuer den Notfall erzeugen
    $restoreLines = @(
        '# LuxLens - Performance-Wiederherstellung (automatisch erzeugt)',
        ('# Erstellt: {0} | Rechner: {1}' -f $meta.Created, $env:COMPUTERNAME),
        ('# Aufruf: powershell -ExecutionPolicy Bypass -File restore.ps1'),
        '',
        ('$settings = Get-Content -LiteralPath "$PSScriptRoot\settings.json" -Raw | ConvertFrom-Json'),
        ('$v = $settings.Values'),
        '',
        'foreach ($r in $v.Registry) {',
        '    if ($null -ne $r.Value) {',
        '        if (-not (Test-Path -LiteralPath $r.Path)) { New-Item -Path $r.Path -Force | Out-Null }',
        '        Set-ItemProperty -Path $r.Path -Name $r.Name -Value $r.Value -Type $r.Type -Force',
        '    }',
        '}',
        'powercfg.exe /hibernate $($v.Hibernation.ToLower())',
        'if ($null -ne $v.PagefileAuto) {',
        '    $cs = Get-CimInstance Win32_ComputerSystem',
        '    Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = [bool]$v.PagefileAuto }',
        '}',
        'foreach ($s in $v.Services) {',
        '    try {',
        '        Set-Service -Name $s.Name -StartupType $s.StartupType',
        '        if ($s.Status -eq "Running") { Start-Service -Name $s.Name } else { Stop-Service -Name $s.Name -Force }',
        '    } catch { Write-Host ("Service {0}: {1}" -f $s.Name, $_.Exception.Message) }',
        '}',
        'if ($v.TcpAutotuning) { netsh.exe int tcp set global autotuninglevel=$($v.TcpAutotuning) }',
        'if ($v.PowerPlanGuid) {',
        '    powercfg.exe /setactive $v.PowerPlanGuid',
        '    if ($LASTEXITCODE -ne 0 -and (Test-Path "$PSScriptRoot\powerplan.pow")) {',
        '        powercfg.exe /import "$PSScriptRoot\powerplan.pow"',
        '    }',
        '}',
        'Write-Host "Performance settings restored."'
    )
    Set-Content -LiteralPath (Join-Path $dir 'restore.ps1') -Value ($restoreLines -join "`r`n") -Encoding UTF8

    if (-not $Quiet) {
        Write-Log ("Performance backup created: {0}" -f $dir) 'OK'
    }
    return $dir
}

function Restore-PerformanceBackup {
    param([Parameter(Mandatory)][string]$BackupDir)
    $json = Join-Path $BackupDir 'settings.json'
    if (-not (Test-Path -LiteralPath $json)) {
        throw ("Kein gueltiges Backup (settings.json fehlt): {0}" -f $BackupDir)
    }
    $meta = Get-Content -LiteralPath $json -Raw -Encoding UTF8 | ConvertFrom-Json
    $v = $meta.Values
    $log = @()

    # Registry-Werte
    foreach ($r in $v.Registry) {
        if ($null -ne $r.Value) {
            try {
                Set-PerfRegValue -Path $r.Path -Name $r.Name -Value $r.Value -Type $r.Type
                $log += ("Registry: {0}\{1} = {2}" -f $r.Path, $r.Name, $r.Value)
            } catch {
                $log += ("Registry FEHLER: {0}\{1} - {2}" -f $r.Path, $r.Name, $_.Exception.Message)
            }
        }
    }

    # Hibernation
    try {
        $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/hibernate', ([string]$v.Hibernation).ToLower()) -TimeoutSec 30
        $log += ("Hibernation: {0}" -f $v.Hibernation)
    } catch { }

    # Virtual Memory (Pagefile)
    if ($null -ne $v.PagefileAuto) {
        try {
            $cs = Get-CimInstance Win32_ComputerSystem
            Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = [bool]$v.PagefileAuto }
            $log += ("Virtual Memory (Pagefile) automatisch: {0}" -f $v.PagefileAuto)
        } catch {
            $log += ("Virtual Memory (Pagefile) FEHLER: {0}" -f $_.Exception.Message)
        }
    }

    # Dienste
    foreach ($s in $v.Services) {
        try {
            Set-Service -Name $s.Name -StartupType $s.StartupType
            if ($s.Status -eq 'Running') { Start-Service -Name $s.Name } else { Stop-Service -Name $s.Name -Force }
            $log += ("Dienst {0}: {1} ({2})" -f $s.Name, $s.Status, $s.StartupType)
        } catch {
            $log += ("Dienst {0} FEHLER: {1}" -f $s.Name, $_.Exception.Message)
        }
    }

    # TCP Auto-Tuning
    if ($v.TcpAutotuning) {
        $r = Invoke-Native -FilePath 'netsh.exe' -Arguments @('int', 'tcp', 'set', 'global', ('autotuninglevel={0}' -f $v.TcpAutotuning)) -TimeoutSec 20
        $log += ("TCP Auto-Tuning: {0}" -f $v.TcpAutotuning)
    }

    # Power Plan
    if ($v.PowerPlanGuid) {
        $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/setactive', $v.PowerPlanGuid) -TimeoutSec 30
        if ($r.ExitCode -ne 0) {
            $pow = Join-Path $BackupDir 'powerplan.pow'
            if (Test-Path -LiteralPath $pow) {
                Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/import', ('"{0}"' -f $pow)) -TimeoutSec 30 | Out-Null
                $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/setactive', $v.PowerPlanGuid) -TimeoutSec 30
            }
        }
        $log += ("Power Plan: {0} ({1})" -f $v.PowerPlanName, $v.PowerPlanGuid)
    }

    Write-Log ("Performance backup restored: {0}" -f $BackupDir) 'OK'
    return ($log -join "`n")
}

function Invoke-PerformanceAction {
    param(
        [Parameter(Mandatory)][string]$Key,
        [string]$Value = ''
    )
    switch ($Key) {
        'PowerPlan'     { return Set-PerformancePowerPlan -Plan $Value }
        'VisualFx'      { return Set-PerformanceVisualFx -Mode $Value }
        'Priority'      { return Set-PerformancePriority -Mode $Value }
        'PagefileAuto'  { return Set-PerformancePagefile -Mode $Value }
        'Hibernation'   { return Set-PerformanceHibernation -Mode $Value }
        'FastStartup'   { return Set-PerformanceFastStartup -Mode $Value }
        'SysMain'       { return Set-PerformanceService -Service 'SysMain' -Mode $Value }
        'WindowsSearch' { return Set-PerformanceService -Service 'WSearch' -Mode $Value }
        'TcpTuning'     { return Set-PerformanceTcpTuning }
        'Recommended'   { return Set-PerformanceRecommended }
        'SsdTrim'       { return Set-PerformanceSsdTrim }
        'NtfsTweaks'    { return Set-PerformanceNtfsTweaks }
        'SafeServices'  { return Set-PerformanceSafeServices }
        'SafeTasks'     { return Set-PerformanceSafeTasks }
        'PowerTuning'   { return Set-PerformancePowerTuning }
        'SessionTuning' { return Set-PerformanceSessionTuning }
        'Profile'       { return Set-PerformanceRoleProfile -Profile $Value }
        default         { throw ("Unknown performance action: {0}" -f $Key) }
    }
}

function Set-PerformanceSsdTrim {
    $done = @()
    foreach ($v in @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' })) {
        $r = Invoke-Native -FilePath 'defrag.exe' -Arguments @(("{0}:" -f $v.DriveLetter), '/O', '/U', '/V') -TimeoutSec 300
        $done += ("{0}: {1}" -f $v.DriveLetter, $(if ($r.ExitCode -eq 0) { 'optimized/retrimmed' } else { 'checked' }))
    }
    return ("Storage optimization done: {0}" -f ($done -join '; '))
}

function Set-PerformanceNtfsTweaks {
    $msg = @()
    $r1 = Invoke-Native -FilePath 'fsutil.exe' -Arguments @('behavior', 'set', 'disable8dot3', '1') -TimeoutSec 20
    if ($r1.ExitCode -eq 0) { $msg += '8.3 short names disabled (faster directory lookups)' }
    $r2 = Invoke-Native -FilePath 'fsutil.exe' -Arguments @('behavior', 'set', 'disablelastaccess', '1') -TimeoutSec 20
    if ($r2.ExitCode -eq 0) { $msg += 'last access timestamp disabled (less NTFS write overhead)' }
    if ($msg.Count -eq 0) { throw 'fsutil tweaks could not be applied.' }
    return ($msg -join '; ')
}

function Set-PerformanceSafeServices {
    $candidates = @('Fax', 'MapsBroker', 'lfsvc', 'RetailDemo', 'SharedAccess', 'WbioSrvc', 'wisvc', 'XblAuthManager', 'XblGameSave')
    $done = @()
    foreach ($n in $candidates) {
        $svc = Get-Service -Name $n -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq 'Running' -and $svc.StartType -ne 'Disabled') {
            try {
                Stop-Service -Name $n -Force -ErrorAction Stop
                Set-Service -Name $n -StartupType Manual
                $done += $n
            } catch { }
        }
    }
    if ($done.Count -eq 0) { return 'No unnecessary services found in the safe list (already stopped or not installed).' }
    return ("Unnecessary services stopped ({0})" -f ($done -join ', '))
}

function Set-PerformanceSafeTasks {
    $targets = @(
        '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser'
        '\Microsoft\Windows\Application Experience\ProgramDataUpdater'
        '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator'
        '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip'
        '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector'
        '\Microsoft\Windows\Maintenance\WinSAT'
    )
    $done = @()
    foreach ($t in $targets) {
        try {
            $task = Get-ScheduledTask -TaskPath (Split-Path $t -Parent) -TaskName (Split-Path $t -Leaf) -ErrorAction Stop
            if ($task.State -ne 'Disabled') {
                Disable-ScheduledTask -InputObject $task -ErrorAction Stop | Out-Null
                $done += (Split-Path $t -Leaf)
            }
        } catch { }
    }
    if ($done.Count -eq 0) { return 'No unnecessary scheduled tasks found in the safe list.' }
    return ("Scheduled tasks disabled ({0})" -f ($done -join ', '))
}

function Set-PerformancePowerTuning {
    $scheme = 'SCHEME_CURRENT'
    $cmds = @(
        @('SUB_PROCESSOR', 'PROCTHROTTLEMIN', '100'),
        @('SUB_PROCESSOR', 'CPMINCORES', '100'),
        @('SUB_PCIEXPRESS', 'ASPM', '0'),
        @('SUB_USB', 'USBSELECTIVE', '0')
    )
    foreach ($c in $cmds) {
        Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/setacvalueindex', $scheme, $c[0], $c[1], $c[2]) -TimeoutSec 20 | Out-Null
    }
    Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/setactive', $scheme) -TimeoutSec 20 | Out-Null
    return 'Power fine-tuning applied (CPU min state 100%, core parking off, PCIe power saving off, USB suspend off).'
}

function Set-PerformanceSessionTuning {
    $msg = @()
    Set-PerfRegValue -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name 'EnableFirstLogonAnimation' -Value 0
    $msg += 'first logon animation disabled'
    Set-PerfRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' -Name 'GlobalUserDisabled' -Value 1
    $msg += 'background apps disabled'
    Set-PerfRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SystemPaneSuggestionsEnabled' -Value 0
    Set-PerfRegValue -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SoftLandingEnabled' -Value 0
    $msg += 'Windows tips/suggestions disabled'
    return ($msg -join '; ')
}

function Set-PerformanceRoleProfile {
    param([ValidateSet('FileServer', 'RdsHost', 'SqlServer', 'SapHost', 'DomainController')][string]$Profile)
    $log = @()
    $log += Set-PerformancePowerPlan -Plan 'High'
    $log += Set-PerformanceVisualFx -Mode 'Performance'
    $log += Set-PerformancePriority -Mode 'Programs'
    $log += Set-PerformanceHibernation -Mode 'Off'
    $log += Set-PerformancePowerTuning
    $log += Set-PerformanceSessionTuning
    $log += Set-PerformanceSafeServices
    $log += Set-PerformanceSafeTasks

    switch ($Profile) {
        'FileServer' {
            $log += Set-PerformanceNtfsTweaks
            Set-PerfRegValue -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name 'LargeSystemCache' -Value 1
            $log += 'large system cache enabled (file server)'
        }
        'RdsHost' {
            $log += Set-PerformanceNtfsTweaks
        }
        'SqlServer' {
            if ((Get-CommandSafe 'sqlcmd.exe') -and @($script:SqlInstances).Count -gt 0) {
                foreach ($inst in $script:SqlInstances) {
                    $memMB = [int]($script:Ctx.TotalRAM_GB * 1024 * 0.75)
                    $dop = [Math]::Max(1, [Math]::Min(8, [int]($script:Ctx.CPUCores / 2)))
                    $r = Invoke-SqlQuery -InstanceName $inst.Name -Query ("EXEC sp_configure 'show advanced options', 1; RECONFIGURE; EXEC sp_configure 'max server memory', {0}; EXEC sp_configure 'max degree of parallelism', {1}; RECONFIGURE;" -f $memMB, $dop) -TimeoutSec 60
                    if ($r -and $r.Ok) { $log += ("SQL {0}: max memory {1} MB, MAXDOP {2}" -f $inst.Name, $memMB, $dop) }
                }
            } else {
                $log += 'SQL: sqlcmd/instances not available - memory settings skipped'
            }
        }
        'SapHost' {
            $log += Set-PerformanceNtfsTweaks
            if ((Get-CommandSafe 'sqlcmd.exe') -and @($script:SqlInstances).Count -gt 0) {
                foreach ($inst in $script:SqlInstances) {
                    $memMB = [int]($script:Ctx.TotalRAM_GB * 1024 * 0.7)
                    $r = Invoke-SqlQuery -InstanceName $inst.Name -Query ("EXEC sp_configure 'show advanced options', 1; RECONFIGURE; EXEC sp_configure 'max server memory', {0}; RECONFIGURE;" -f $memMB) -TimeoutSec 60
                    if ($r -and $r.Ok) { $log += ("SQL {0}: max memory {1} MB (SAP B1 DB)" -f $inst.Name, $memMB) }
                }
            }
        }
        'DomainController' {
            $log += Set-PerformanceNtfsTweaks
        }
    }
    return ("Profile '{0}' applied:" -f $Profile) + "`n" + (($log | Where-Object { $_ }) -join "`n")
}
