# ============================================================================
#  LuxLens - Checks.DeepSystem.ps1
#  Deep Scan: hardware/OS health, security deep check, system timeline
# ============================================================================

function Invoke-DeepSystemChecks {
    Invoke-Check -Category 'DeepScan' -Name 'Deep: hardware health (WHEA/BIOS/TPM)' -Script { Test-DeepHardware }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: security hardening (NTLM/TLS/exclusions)' -Script { Test-DeepSecurity }
    Invoke-Check -Category 'DeepScan' -Name 'Deep: system timeline' -Script { Test-DeepTimeline }
}

function Test-DeepHardware {
    # WHEA hardware errors
    $whea = @()
    foreach ($id in @(17, 18, 19, 20, 46, 47)) {
        try {
            $whea += @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; Id = $id; StartTime = (Get-Date).AddDays(-1 * $script:CtxEventDays) } -MaxEvents 50 -ErrorAction Stop)
        } catch { }
    }
    if ($whea.Count -gt 0) {
        $sample = ($whea | Select-Object -First 3 | ForEach-Object { "ID {0} {1}: {2}" -f $_.Id, $_.TimeCreated.ToString('MM-dd HH:mm'), (Trunc $_.Message 180) }) -join ' | '
        Add-Finding -Category 'DeepScan' -Id 'DEEP-HW-WHEA' -Severity 'HIGH' `
            -Title ("WHEA hardware errors: {0} events in the last {1} days" -f $whea.Count, $script:CtxEventDays) `
            -Evidence $sample `
            -Recommendation 'Check CPU/RAM/mainboard (WHEA reports machine hardware errors). Save dumps/SEL, test or replace components.' | Out-Null
    } else {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-HW-WHEA' -Severity 'OK' -Title 'No WHEA hardware errors in the period' | Out-Null
    }

    # Thermal throttling
    $thermal = @()
    try {
        $thermal = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 37; StartTime = (Get-Date).AddDays(-1 * $script:CtxEventDays) } -MaxEvents 20 -ErrorAction Stop)
    } catch { }
    if ($thermal.Count -gt 0) {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-HW-THERM' -Severity 'MEDIUM' `
            -Title ("Thermal throttling reported (Kernel-Power 37): {0}x" -f $thermal.Count) `
            -Recommendation 'Check cooling/ambient temperature - throttling costs performance and can trigger outages.' | Out-Null
    }

    # BIOS/firmware
    $bios = Get-CimInstance Win32_BIOS
    $biosAge = $null
    try { $biosAge = [math]::Round(((Get-Date) - $bios.ReleaseDate).TotalDays / 365, 1) } catch { }
    if ($biosAge -and $biosAge -gt 4) {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-HW-BIOS' -Severity 'LOW' `
            -Title ("BIOS/firmware is {0} years old ({1})" -f $biosAge, $bios.SMBIOSBIOSVersion) `
            -Recommendation 'Check vendor firmware updates (stability, microcode, security fixes).' | Out-Null
    } else {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-HW-BIOS' -Severity 'INFO' `
            -Title ("BIOS: {0} ({1})" -f $bios.SMBIOSBIOSVersion, $(if ($biosAge) { "$biosAge years" } else { 'date unknown' })) | Out-Null
    }

    # TPM
    $tpm = Get-CimInstance -Namespace 'root\cimv2\security\microsofttpm' -ClassName Win32_Tpm -ErrorAction SilentlyContinue
    if ($tpm) {
        $tpmOk = [bool]($tpm.IsEnabled_InitialValue -and $tpm.IsActivated_InitialValue)
        Add-Finding -Category 'DeepScan' -Id 'DEEP-HW-TPM' -Severity $(if ($tpmOk) { 'OK' } else { 'LOW' }) `
            -Title ("TPM present (version {0}) - enabled: {1}" -f $tpm.SpecVersion, $tpmOk) | Out-Null
    } else {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-HW-TPM' -Severity 'INFO' -Title 'No TPM detected (or not readable)' | Out-Null
    }

    # Crash dumps with age
    $dumpDir = Join-Path $env:SystemRoot 'Minidump'
    if (Test-Path $dumpDir) {
        $dumps = @(Get-ChildItem $dumpDir -Filter *.dmp -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 5)
        if ($dumps.Count -gt 0) {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-HW-DUMP' -Severity 'INFO' `
                -Title ("Latest crash dumps: {0}" -f (($dumps | ForEach-Object { "{0} ({1})" -f $_.Name, $_.LastWriteTime.ToString('yyyy-MM-dd') }) -join ', ')) `
                -Recommendation 'On bluescreens: run WinDbg "!analyze -v" on the newest file.' | Out-Null
        }
    }
}

function Test-DeepSecurity {
    # NTLM level
    $lm = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' 'LmCompatibilityLevel' 3
    if ($lm -lt 5) {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-SEC-NTLM' -Severity 'MEDIUM' `
            -Title ("NTLM LmCompatibilityLevel = {0} (older protocols allowed)" -f $lm) `
            -Recommendation 'Raise to 5 (NTLMv2 only) after checking legacy devices.' `
            -FixCommands @("Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name LmCompatibilityLevel -Value 5") | Out-Null
    } else {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-SEC-NTLM' -Severity 'OK' -Title ("NTLM level hardened (LmCompatibilityLevel={0})" -f $lm) | Out-Null
    }

    # TLS versions / SSL3
    $protoRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\SCHANNEL\Protocols'
    $weak = @()
    foreach ($proto in @('SSL 3.0', 'TLS 1.0', 'TLS 1.1')) {
        $srv = Get-RegValue (Join-Path $protoRoot "$proto\Server") 'Enabled' $null
        $cli = Get-RegValue (Join-Path $protoRoot "$proto\Client") 'Enabled' $null
        if ($srv -eq 1 -or $cli -eq 1) { $weak += $proto }
    }
    if ($weak.Count -gt 0) {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-SEC-TLS' -Severity 'MEDIUM' `
            -Title ("Outdated protocols enabled: {0}" -f ($weak -join ', ')) `
            -Recommendation 'Disable SSL 3.0/TLS 1.0/1.1 (SCHANNEL), enforce TLS 1.2+.' | Out-Null
    } else {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-SEC-TLS' -Severity 'OK' -Title 'No outdated TLS/SSL protocols enabled' | Out-Null
    }

    # Defender exclusions
    try {
        $mp = Get-MpPreference -ErrorAction Stop
        $excl = @($mp.ExclusionPath) + @($mp.ExclusionProcess) + @($mp.ExclusionExtension)
        if ($excl.Count -gt 0) {
            Add-Finding -Category 'DeepScan' -Id 'DEEP-SEC-EXCL' -Severity 'LOW' `
                -Title ("Defender exclusions configured: {0} entries" -f $excl.Count) `
                -Evidence (Trunc ($excl -join ', ') 600) `
                -Recommendation 'Review exclusions - every excluded path/application is a blind spot for the antivirus.' | Out-Null
        }
    } catch { }

    # WinRM transport
    $winrm = Get-Service WinRM -ErrorAction SilentlyContinue
    if ($winrm -and $winrm.Status -eq 'Running') {
        $https = $false
        try {
            $https = [bool]((winrm enumerate winrm/config/Listener 2>$null | Out-String) -match 'Transport = HTTPS')
        } catch { }
        Add-Finding -Category 'DeepScan' -Id 'DEEP-SEC-WINRM' -Severity $(if ($https) { 'OK' } else { 'LOW' }) `
            -Title ("WinRM active - listener transport: {0}" -f $(if ($https) { 'HTTPS' } else { 'HTTP (unencrypted)' })) `
            -Recommendation $(if ($https) { 'OK.' } else { 'Use WinRM only in trusted networks or set up an HTTPS listener with a certificate.' }) | Out-Null
    }

    # SMB client signing
    $req = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters' 'RequireSecuritySignature' 0
    if ($req -eq 0) {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-SEC-SMBC' -Severity 'LOW' `
            -Title 'SMB client signing is not enforced' `
            -Recommendation 'Set RequireSecuritySignature=1 (LanmanWorkstation) when all servers sign.' | Out-Null
    }
}

function Test-DeepTimeline {
    $since = (Get-Date).AddDays(-1 * $script:CtxEventDays)
    $rows = New-Object System.Collections.ArrayList

    $collect = @(
        @{ Id = 6005; T = 'System boot' }, @{ Id = 6006; T = 'Shutdown' },
        @{ Id = 41;   T = 'Unexpected restart' }, @{ Id = 6008; T = 'Unexpected shutdown' },
        @{ Id = 1001; T = 'BugCheck/crash' }
    )
    foreach ($c in $collect) {
        try {
            $evts = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = $c.Id; StartTime = $since } -MaxEvents 30 -ErrorAction Stop)
            foreach ($e in $evts) { [void]$rows.Add([pscustomobject]@{ Time = $e.TimeCreated; Text = $c.T }) }
        } catch { }
    }
    try {
        $wu = @(Get-WinEvent -FilterHashtable @{ LogName = 'Setup'; StartTime = $since } -MaxEvents 30 -ErrorAction Stop)
        foreach ($e in $wu) { [void]$rows.Add([pscustomobject]@{ Time = $e.TimeCreated; Text = ("Update/setup (ID {0})" -f $e.Id) }) }
    } catch { }

    if ($rows.Count -eq 0) {
        Add-Finding -Category 'DeepScan' -Id 'DEEP-TL-000' -Severity 'OK' `
            -Title ("No system events in the timeline ({0} days)" -f $script:CtxEventDays) | Out-Null
        return
    }

    $timeline = ($rows | Sort-Object Time -Descending | ForEach-Object { "{0} | {1}" -f $_.Time.ToString('yyyy-MM-dd HH:mm:ss'), $_.Text }) -join "`r`n"
    Save-Raw -Name 'Timeline_System' -Content $timeline -SubDir 'DeepScan' | Out-Null

    $reboots = @($rows | Where-Object { $_.Text -match 'boot|restart|Shutdown' }).Count
    $crashes = @($rows | Where-Object { $_.Text -match 'crash|BugCheck|Unexpected' }).Count
    $sev = if ($crashes -gt 0) { 'MEDIUM' } else { 'INFO' }
    Add-Finding -Category 'DeepScan' -Id 'DEEP-TL-001' -Severity $sev `
        -Title ("System timeline: {0} events, including {1} reboots and {2} unexpected events" -f $rows.Count, $reboots, $crashes) `
        -Evidence (Trunc ($timeline -replace "`r`n", ' | ') 700) `
        -Recommendation 'Timeline in RawExports\DeepScan\Timeline_System.txt - spot connections (e.g. update -> reboot -> error).' | Out-Null
}
