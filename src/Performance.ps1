# ============================================================================
#  LuxLens - Performance.ps1
#  Liest und setzt Windows-Performance-Einstellungen (GUI-Reiter "Performance")
# ============================================================================

function Get-PerformanceState {
    $state = [ordered]@{}

    # --- Energieplan ---
    $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/getactivescheme') -TimeoutSec 20
    if ($r.Output -match '([0-9a-fA-F\-]{36})\s*\((.+?)\)') {
        $state['Energieplan'] = $Matches[2].Trim()          # deutsche Ausgabe: GUID (Name)
    } elseif ($r.Output -match ':\s*(.+?)\s*\(([0-9a-fA-F\-]{36})\)') {
        $state['Energieplan'] = $Matches[1].Trim()          # englische Ausgabe: Name (GUID)
    } else {
        $state['Energieplan'] = (Trunc $r.Output 60)
    }

    # --- Visuelle Effekte ---
    $shadow = Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ListviewShadow' 1
    $anim   = Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations' 1
    $state['Visuelle Effekte'] = if ($shadow -eq 0 -and $anim -eq 0) { 'Optimiert fuer Leistung' } else { 'Standard (optische Effekte)' }

    # --- Prozessorplanung ---
    $wps = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' 'Win32PrioritySeparation' 2
    $state['Prozessorplanung'] = switch ([int]$wps) {
        38 { 'Anwendungen bevorzugt' }
        24 { 'Hintergrunddienste bevorzugt' }
        2  { 'Windows-Standard' }
        default { ("Unbekannt (Wert {0})" -f $wps) }
    }

    # --- Auslagerungsdatei ---
    try {
        $auto = (Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).AutomaticManagedPagefile
        $state['Auslagerungsdatei'] = if ($auto) { 'Automatisch verwaltet' } else { 'Manuell konfiguriert' }
    } catch {
        $state['Auslagerungsdatei'] = 'unbekannt'
    }

    # --- Ruhezustand ---
    $hiberEnabled = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' 'HibernateEnabled' 1
    $hiberFile = Test-Path -Path (Join-Path $env:SystemRoot 'hiberfil.sys')
    $state['Ruhezustand'] = if ($hiberEnabled -eq 1 -and $hiberFile) { 'Aktiv' } else { 'Deaktiviert' }

    # --- Schnellstart ---
    $fast = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled' 1
    $state['Schnellstart (Fast Startup)'] = if ($fast -eq 1 -and $hiberEnabled -eq 1) { 'Aktiv' } else { 'Deaktiviert' }

    # --- Dienste ---
    foreach ($svcName in @('SysMain', 'WSearch')) {
        $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
        $label = if ($svcName -eq 'SysMain') { 'SysMain (Superfetch)' } else { 'Windows Suche (Indexer)' }
        if ($svc) {
            $state[$label] = ("{0} (Start: {1})" -f $svc.Status, $svc.StartType)
        } else {
            $state[$label] = 'nicht installiert'
        }
    }

    # --- TCP Auto-Tuning ---
    $tcp = Invoke-Native -FilePath 'netsh.exe' -Arguments @('int', 'tcp', 'show', 'global') -TimeoutSec 20
    if ($tcp.Output -match '(?i)(empfangsfenster|auto[- ]?tuning|abstimmungsgrad)[^:]*:\s*(\S+)') {
        $state['TCP Auto-Tuning'] = $Matches[2]
    } else {
        $state['TCP Auto-Tuning'] = 'unbekannt'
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
            throw ("Energieplan konnte nicht gesetzt werden: {0}" -f (Trunc ($r.Output + ' ' + $r.Error) 200))
        }
    }
    return ("Energieplan aktiv: {0}" -f (Trunc (Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/getactivescheme') -TimeoutSec 20).Output 80))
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
        return 'Visuelle Effekte auf "beste Leistung" optimiert (wirkt nach Abmelden/Neustart vollstaendig).'
    } else {
        Set-PerfRegValue -Path $ve -Name VisualFXSetting -Value 1
        Set-PerfRegValue -Path $adv -Name ListviewShadow -Value 1
        Set-PerfRegValue -Path $adv -Name ListviewAlphaSelect -Value 1
        Set-PerfRegValue -Path $adv -Name TaskbarAnimations -Value 1
        Set-PerfRegValue -Path $adv -Name IconsOnly -Value 0
        Set-PerfRegValue -Path $wm -Name MinAnimate -Value 1 -Type String
        Set-PerfRegValue -Path $dw -Name EnableAeroPeek -Value 1
        return 'Visuelle Effekte auf Standard ("beste Erscheinung") gesetzt.'
    }
}

function Set-PerformancePriority {
    param([ValidateSet('Programs', 'Background')][string]$Mode)
    $value = if ($Mode -eq 'Programs') { 38 } else { 24 }
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl' -Name 'Win32PrioritySeparation' -Value $value -Type DWord
    $label = if ($Mode -eq 'Programs') { 'Anwendungen bevorzugt' } else { 'Hintergrunddienste bevorzugt' }
    return ("Prozessorplanung: {0} (wirkt nach Neustart vollstaendig)." -f $label)
}

function Set-PerformancePagefile {
    param([ValidateSet('On', 'Off')][string]$Mode)
    $cs = Get-CimInstance Win32_ComputerSystem
    Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = ($Mode -eq 'On') }
    return ("Auslagerungsdatei wird jetzt {0} (wirkt nach Neustart)." -f $(if ($Mode -eq 'On') { 'automatisch verwaltet' } else { 'manuell verwaltet' }))
}

function Set-PerformanceHibernation {
    param([ValidateSet('On', 'Off')][string]$Mode)
    $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/hibernate', $Mode.ToLower()) -TimeoutSec 30
    if ($r.ExitCode -ne 0) { throw ("powercfg /hibernate schlug fehl: {0}" -f (Trunc ($r.Output + $r.Error) 200)) }
    if ($Mode -eq 'Off') {
        return 'Ruhezustand deaktiviert (hiberfil.sys wird entfernt - spart oft mehrere GB). Schnellstart ist damit ebenfalls deaktiviert.'
    }
    return 'Ruhezustand aktiviert (Schnellstart kann wieder genutzt werden).'
}

function Set-PerformanceFastStartup {
    param([ValidateSet('On', 'Off')][string]$Mode)
    $value = if ($Mode -eq 'On') { 1 } else { 0 }
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled' -Value $value -Type DWord
    return ("Schnellstart (Fast Startup) {0} (wirkt nach Neustart)." -f $(if ($Mode -eq 'On') { 'aktiviert' } else { 'deaktiviert' }))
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
        return ("Dienst {0} gestartet (Autostart)." -f $Service)
    } else {
        Stop-Service -Name $Service -Force
        Set-Service -Name $Service -StartupType Manual
        return ("Dienst {0} gestoppt (manueller Start)." -f $Service)
    }
}

function Set-PerformanceTcpTuning {
    $r = Invoke-Native -FilePath 'netsh.exe' -Arguments @('int', 'tcp', 'set', 'global', 'autotuninglevel=normal') -TimeoutSec 20
    if ($r.ExitCode -ne 0) { throw ("netsh schlug fehl: {0}" -f (Trunc ($r.Output + $r.Error) 200)) }
    return 'TCP Receive Window Auto-Tuning auf "normal" gesetzt.'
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

    # Aktiver Energieplan (GUID + Name)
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

    # Ruhezustand / Auslagerungsdatei / TCP (effektiver Zustand inkl. hiberfil.sys)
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
        [string]$Reason = 'manuell',
        [switch]$Quiet
    )
    if (-not $BackupRoot) { throw 'Kein Backup-Ziel angegeben.' }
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

    # Energieplan als .pow exportieren (inkl. aller Unterschemata)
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
        'Write-Host "Performance-Einstellungen wiederhergestellt."'
    )
    Set-Content -LiteralPath (Join-Path $dir 'restore.ps1') -Value ($restoreLines -join "`r`n") -Encoding UTF8

    if (-not $Quiet) {
        Write-Log ("Performance-Backup erstellt: {0}" -f $dir) 'OK'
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

    # Ruhezustand
    try {
        $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/hibernate', ([string]$v.Hibernation).ToLower()) -TimeoutSec 30
        $log += ("Ruhezustand: {0}" -f $v.Hibernation)
    } catch { }

    # Auslagerungsdatei
    if ($null -ne $v.PagefileAuto) {
        try {
            $cs = Get-CimInstance Win32_ComputerSystem
            Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = [bool]$v.PagefileAuto }
            $log += ("Auslagerungsdatei automatisch: {0}" -f $v.PagefileAuto)
        } catch {
            $log += ("Auslagerungsdatei FEHLER: {0}" -f $_.Exception.Message)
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

    # Energieplan
    if ($v.PowerPlanGuid) {
        $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/setactive', $v.PowerPlanGuid) -TimeoutSec 30
        if ($r.ExitCode -ne 0) {
            $pow = Join-Path $BackupDir 'powerplan.pow'
            if (Test-Path -LiteralPath $pow) {
                Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/import', ('"{0}"' -f $pow)) -TimeoutSec 30 | Out-Null
                $r = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/setactive', $v.PowerPlanGuid) -TimeoutSec 30
            }
        }
        $log += ("Energieplan: {0} ({1})" -f $v.PowerPlanName, $v.PowerPlanGuid)
    }

    Write-Log ("Performance-Backup wiederhergestellt: {0}" -f $BackupDir) 'OK'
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
        default         { throw ("Unbekannte Performance-Aktion: {0}" -f $Key) }
    }
}
