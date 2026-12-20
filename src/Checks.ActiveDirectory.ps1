# ============================================================================
#  LuxLens - Checks.ActiveDirectory.ps1
#  DC-Pruefung, Replikation, FSMO, DNS, SYSVOL, AD-Sicherheit, Mitgliedsserver
# ============================================================================

function Get-AdModuleAvailable {
    return (Get-CommandSafe 'Get-ADDomain')
}

function Test-DomainJoin {
    if ($script:Ctx.PartOfDomain -ne $true) {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-JOIN-000' -Severity 'INFO' `
            -Title 'Computer is not a domain member (workgroup)' `
            -Detail ("Domain/Group: {0}" -f $script:Ctx.Domain) `
            -Recommendation 'Domain-specific checks are skipped.' | Out-Null
        return
    }

    # Sicheren Kanal testen (auch auf DCs gueltig)
    $sc = $null
    try {
        $sc = Test-ComputerSecureChannel -Verbose -ErrorAction Stop
    } catch {
        $sc = $null
    }
    if ($sc -eq $true) {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-JOIN-001' -Severity 'OK' `
            -Title 'The secure channel to the domain is intact (secure channel)' | Out-Null
    } elseif ($sc -eq $false) {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-JOIN-001' -Severity 'CRITICAL' `
            -Title 'The secure channel to the domain is BROKEN' `
            -Detail 'The computer account password no longer matches the DC. Logons/RDP may fail.' `
            -Recommendation 'Repair the secure channel or rejoin the computer to the domain.' `
            -FixCommands @('Test-ComputerSecureChannel -Repair -Credential (Get-Credential)', 'Reset-ComputerMachinePassword -Server <DC> -Credential (Get-Credential)') | Out-Null
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-JOIN-001' -Severity 'MEDIUM' `
            -Title 'Secure channel test cannot be executed' `
            -Detail 'Test-ComputerSecureChannel reported an error - result unknown.' `
            -Recommendation 'Check manually: Test-ComputerSecureChannel -Verbose' | Out-Null
    }

    # Anmeldeserver / DC-Connectivity
    # WICHTIG: /dsgetdc:<domain> muss als EIN Argument uebergeben werden. Bei zwei
    # Argumenten zeigt nltest nur den Hilfetest an - der Check schlug dadurch
    # IMMER fehl ("kein DC erreichbar"), unabhaengig vom echten Zustand.
    $dc = $null
    if ($script:Ctx.Domain) {
        for ($try = 1; $try -le 3; $try++) {
            $dc = Invoke-Native -FilePath 'nltest.exe' -Arguments @('/dsgetdc:{0}' -f $script:Ctx.Domain) -TimeoutSec 30
            if ($dc.ExitCode -eq 0) { break }
            # direkt nach einem Neustart braucht Netlogon/DNS oft einen Moment
            if ($try -lt 3) { Start-Sleep -Seconds 5 }
        }
    }
    Save-Raw -Name 'AD_Nltest_dsgetdc' -Content $(if ($dc) { ($dc.Output + "`r`n" + $dc.Error).Trim() } else { 'not run (no domain name known)' }) -SubDir 'Commands' | Out-Null
    if ($dc -and $dc.ExitCode -eq 0) {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-JOIN-002' -Severity 'OK' `
            -Title 'Domain controller reachability OK (nltest /dsgetdc)' `
            -Evidence (Trunc $dc.Output 400) | Out-Null
    } else {
        # Gegenprobe DNS: sind DCs registriert, dann ist es meist nur ein
        # Zeitpunkt-Problem (z.B. kurz nach dem Neustart) und kein echter Ausfall
        $srvOk = $false
        try {
            if (Resolve-DnsName -Name ('_ldap._tcp.dc._msdcs.{0}' -f $script:Ctx.Domain) -Type SRV -ErrorAction Stop) { $srvOk = $true }
        } catch { }
        $bootNote = ''
        try {
            $upMin = [int]((Get-Date) - $script:Ctx.LastBoot).TotalMinutes
            if ($upMin -ge 0 -and $upMin -lt 10) {
                $bootNote = (" The system was restarted {0} minutes ago - directly after a reboot DC discovery can fail briefly." -f $upMin)
            }
        } catch { }
        $ev = (Trunc (($dc.Output + ' ' + $dc.Error).Trim()) 400)
        if ($srvOk) {
            Add-Finding -Category 'ActiveDirectory' -Id 'AD-JOIN-002' -Severity 'MEDIUM' `
                -Title 'DC discovery via nltest failed (DNS still knows domain controllers)' `
                -Evidence $ev `
                -Detail ("The DNS SRV records for _ldap._tcp.dc._msdcs.{0} resolve, so domain controllers exist and are registered.{1}" -f $script:Ctx.Domain, $bootNote) `
                -Recommendation 'Usually a temporary condition (e.g. right after a reboot) - re-run the analysis. Otherwise check the DNS client configuration and network access to the DC.' `
                -FixCommands @("nltest.exe /dsgetdc:$($script:Ctx.Domain) /force", "Resolve-DnsName -Name '_ldap._tcp.dc._msdcs.$($script:Ctx.Domain)' -Type SRV") | Out-Null
        } else {
            Add-Finding -Category 'ActiveDirectory' -Id 'AD-JOIN-002' -Severity 'HIGH' `
                -Title 'No domain controller reachable (nltest /dsgetdc fails)' `
                -Evidence $ev `
                -Detail ("nltest could not find a domain controller for {0}.{1}" -f $script:Ctx.Domain, $bootNote) `
                -Recommendation 'Check DNS configuration, network and DC availability.' `
                -FixCommands @("nltest.exe /dsgetdc:$($script:Ctx.Domain) /force", "Resolve-DnsName -Name '_ldap._tcp.dc._msdcs.$($script:Ctx.Domain)' -Type SRV") | Out-Null
        }
    }
}

function Test-DcServices {
    $required = @(
        @{ Name = 'NTDS';        Desc = 'Active Directory Domain Services' },
        @{ Name = 'Netlogon';    Desc = 'Netlogon' },
        @{ Name = 'KDC';         Desc = 'Kerberos Key Distribution Center' },
        @{ Name = 'ADWS';        Desc = 'Active Directory Web Services' },
        @{ Name = 'DNS';         Desc = 'DNS-Server' },
        @{ Name = 'W32Time';     Desc = 'Windows Time' },
        @{ Name = 'DFSR';        Desc = 'DFS-Replikation' },
        @{ Name = 'LanmanServer';Desc = 'Server' }
    )
    foreach ($s in $required) {
        $svc = Get-Service -Name $s.Name -ErrorAction SilentlyContinue
        if (-not $svc) {
            if ($s.Name -eq 'DNS') {
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-SVC-DNS' -Severity 'MEDIUM' `
                    -Title 'DNS server service is not installed on the DC' `
                    -Recommendation 'AD requires a DNS server (integrated AD DNS). Install the DNS role or document an external DNS server.' | Out-Null
            }
            continue
        }
        if ($svc.Status -ne 'Running') {
            Add-Finding -Category 'ActiveDirectory' -Id ("DC-SVC-{0}" -f $s.Name) -Severity 'CRITICAL' `
                -Title ("DC-Dienst nicht aktiv: {0} ({1})" -f $s.Desc, $s.Name) `
                -Detail ("Status: {0} | Starttyp: {1}" -f $svc.Status, $svc.StartType) `
                -Recommendation 'Start the service immediately - logon/replication does not work without it.' `
                -FixCommands @(("Start-Service -Name '{0}'" -f $s.Name), ("Set-Service -Name '{0}' -StartupType Automatic" -f $s.Name)) | Out-Null
        } else {
            Add-Finding -Category 'ActiveDirectory' -Id ("DC-SVC-{0}" -f $s.Name) -Severity 'OK' `
                -Title ("DC-Dienst aktiv: {0}" -f $s.Desc) | Out-Null
        }
    }
}

function Test-DcFsmo {
    $fsmo = @()
    if (Get-CommandSafe 'netdom.exe') {
        $r = Invoke-Native -FilePath 'netdom.exe' -Arguments @('query','fsmo') -TimeoutSec 60
        Save-Raw -Name 'AD_FSMO' -Content $r.Output -SubDir 'Commands' | Out-Null
        $fsmo = @($r.Output -split "`r?`n" | Where-Object { $_ -match '\S' })
    }
    if ($fsmo.Count -eq 0 -and (Get-AdModuleAvailable)) {
        try {
            $d = Get-ADDomain -ErrorAction Stop
            $f = Get-ADForest -ErrorAction Stop
            $fsmo = @(
                "Schema master               $($f.SchemaMaster)",
                "Domain naming master        $($f.DomainNamingMaster)",
                "PDC                         $($d.PDCEmulator)",
                "RID pool manager            $($d.RIDMaster)",
                "Infrastructure master       $($d.InfrastructureMaster)"
            )
            Save-Raw -Name 'AD_FSMO' -Content ($fsmo -join "`r`n") -SubDir 'Commands' | Out-Null
        } catch { }
    }

    if ($fsmo.Count -eq 0) {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-FSMO-000' -Severity 'SKIPPED' `
            -Title 'FSMO roles could not be determined (netdom/AD module missing)' | Out-Null
        return
    }

    $pdcLine = $fsmo | Where-Object { $_ -match 'PDC' }
    $isLocalPdc = ($pdcLine -match $env:COMPUTERNAME)
    Add-Finding -Category 'ActiveDirectory' -Id 'DC-FSMO-001' -Severity 'INFO' `
        -Title ('FSMO-Rollen: ' + ($fsmo -join ' | ')) `
        -Evidence ("PDC-Emulator-Rolle auf diesem Rechner: {0}" -f $isLocalPdc) `
        -Recommendation 'Check that all FSMO roles are on reachable DCs (no "dead" role).' | Out-Null

    # PDC = Zeitquelle?
    if ($isLocalPdc) {
        $cfg = Invoke-Native -FilePath 'w32tm.exe' -Arguments @('/query','/configuration') -TimeoutSec 20
        if ($cfg.Output -match 'Type:\s*NT5DS') {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-FSMO-002' -Severity 'MEDIUM' `
                -Title 'PDC emulator does not sync against an external time source' `
                -Detail 'The PDC emulator is the time source for the whole domain. Type is NT5DS (domain hierarchy) but should be NTP/external.' `
                -Recommendation 'Configure an external NTP source on the PDC emulator.' `
                -FixCommands @('w32tm.exe /config /manualpeerlist:"time.windows.com,0x8 pool.ntp.org,0x8" /syncfromflags:manual /reliable:yes /update', 'Restart-Service W32Time', 'w32tm.exe /resync /force') | Out-Null
        }
    }
}

function Test-DcReplication {
    if (Get-CommandSafe 'repadmin.exe') {
        $sum = Invoke-Native -FilePath 'repadmin.exe' -Arguments @('/replsummary') -TimeoutSec 120
        Save-Raw -Name 'AD_ReplSummary' -Content $sum.Output -SubDir 'Commands' | Out-Null

        $fails = @()
        foreach ($line in ($sum.Output -split "`r?`n")) {
            if ($line -match '^\s*\S+\s+\S+\s+(\d+)\s*/\s*(\d+)\s+(\d+)\s*(.*)$') {
                $failCount = [int]$Matches[1]
                if ($failCount -gt 0) { $fails += $line.Trim() }
            }
        }
        if ($fails.Count -gt 0) {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-REPL-001' -Severity 'CRITICAL' `
                -Title ("AD-Replikation: {0} Partner mit Fehlern" -f $fails.Count) `
                -Evidence (Trunc ($fails -join ' | ') 700) `
                -Recommendation 'Resolve replication errors immediately (RPC ports, DNS, DC reachability). Details: repadmin /showrepl * /csv' `
                -FixCommands @('repadmin.exe /replsummary', 'repadmin.exe /showrepl * /verbose', 'repadmin.exe /syncall /AdeP') | Out-Null
        } else {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-REPL-001' -Severity 'OK' `
                -Title 'AD replication: no errors in repadmin /replsummary' | Out-Null
        }

        $showrepl = Invoke-Native -FilePath 'repadmin.exe' -Arguments @('/showrepl','*','/verbose') -TimeoutSec 120
        Save-Raw -Name 'AD_ShowRepl' -Content $showrepl.Output -SubDir 'Commands' -TruncateChars 400000 | Out-Null
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-REPL-000' -Severity 'SKIPPED' `
            -Title 'repadmin.exe not available - replication check skipped' | Out-Null
    }

    if (Get-AdModuleAvailable) {
        try {
            $fails = @(Get-ADReplicationFailure -Target $env:COMPUTERNAME -Scope Domain -ErrorAction Stop)
            if ($fails.Count -gt 0) {
                $detail = ($fails | ForEach-Object { "{0}: {1} ({2})" -f $_.Partner, $_.FailureType, $_.LastError }) -join ' | '
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-REPL-002' -Severity 'CRITICAL' `
                    -Title ("Get-ADReplicationFailure meldet {0} Fehler" -f $fails.Count) `
                    -Detail (Trunc $detail 700) `
                    -Recommendation 'Check replication partners and error codes.' | Out-Null
            } else {
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-REPL-002' -Severity 'OK' `
                    -Title 'No AD replication errors (Get-ADReplicationFailure)' | Out-Null
            }
        } catch {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-REPL-002' -Severity 'SKIPPED' `
                -Title 'AD replication errors could not be queried' -Detail $_.Exception.Message | Out-Null
        }
    }
}

function Test-DcDiag {
    if (-not (Get-CommandSafe 'dcdiag.exe')) {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-DIAG-000' -Severity 'SKIPPED' `
            -Title 'dcdiag.exe not available - DC diagnosis skipped' | Out-Null
        return
    }
    Write-Log 'Running dcdiag (may take a while) ...' 'INFO'
    $r = Invoke-Native -FilePath 'dcdiag.exe' -Arguments @('/c','/q') -TimeoutSec 240
    $out = $r.Output
    if ($r.TimedOut) { $out += "`r`n[dcdiag Timeout]" }
    Save-Raw -Name 'AD_DCDiag' -Content $out -SubDir 'Commands' | Out-Null

    $failedTests = @()
    foreach ($line in ($out -split "`r?`n")) {
        if ($line -match 'failed test\s+(\w+)') { $failedTests += $Matches[1] }
    }
    $failedTests = @($failedTests | Select-Object -Unique)

    if ($failedTests.Count -eq 0 -and -not $r.TimedOut) {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-DIAG-001' -Severity 'OK' `
            -Title 'dcdiag: no failed tests' | Out-Null
    } elseif ($failedTests.Count -gt 0) {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-DIAG-001' -Severity 'HIGH' `
            -Title ("dcdiag: failed tests: {0}" -f ($failedTests -join ', ')) `
            -Detail (Trunc $out 900) `
            -Recommendation 'Analyze failed tests individually: dcdiag /test:<name> /v. Often: DNS, SysVolCheck, Services, Advertising.' `
            -FixCommands @(("dcdiag.exe /test:{0} /v" -f ($failedTests -join ' /test:'))) | Out-Null
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-DIAG-001' -Severity 'MEDIUM' `
            -Title 'dcdiag: result incomplete (timeout)' `
            -Detail (Trunc $out 600) `
            -Recommendation 'Run dcdiag manually: dcdiag /c /v' | Out-Null
    }
}

function Test-DcShares {
    $shares = @()
    try {
        $shares = @(Get-SmbShare -ErrorAction Stop | Where-Object { $_.Name -in @('SYSVOL','NETLOGON','ADMIN$','C$') })
    } catch {
        $r = Invoke-Native -FilePath 'net.exe' -Arguments @('share') -TimeoutSec 30
        $shares = @($r.Output -split "`r?`n" | Where-Object { $_ -match '^(SYSVOL|NETLOGON)\s' })
    }
    $names = @($shares | ForEach-Object { if ($_ -is [string]) { ($_ -split '\s+')[0] } else { $_.Name } })

    foreach ($req in @('SYSVOL','NETLOGON')) {
        if ($names -contains $req) {
            Add-Finding -Category 'ActiveDirectory' -Id ("DC-SHARE-{0}" -f $req) -Severity 'OK' `
                -Title ("Freigabe vorhanden: {0}" -f $req) | Out-Null
        } else {
            Add-Finding -Category 'ActiveDirectory' -Id ("DC-SHARE-{0}" -f $req) -Severity 'CRITICAL' `
                -Title ("Freigabe fehlt auf dem DC: {0}" -f $req) `
                -Recommendation ("Without {0} group policies/logon scripts cannot be loaded. Check DFS-R replication and shares." -f $req) | Out-Null
        }
    }

    # GPT.ini / SYSVOL-Zugriff testen
    $sysvolPath = "\\$($script:Ctx.Hostname)\SYSVOL"
    try {
        $gpos = @(Get-ChildItem -Path (Join-Path $sysvolPath "$($script:Ctx.Domain)\Policies") -Directory -ErrorAction Stop)
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-SHARE-GPT' -Severity 'OK' `
            -Title ("SYSVOL accessible, {0} GPO folders found" -f $gpos.Count) | Out-Null
    } catch {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-SHARE-GPT' -Severity 'HIGH' `
            -Title 'SYSVOL not accessible (group policy folders missing)' `
            -Detail $_.Exception.Message `
            -Recommendation 'Check DFS-R/FRS replication and the permissions of the SYSVOL share.' | Out-Null
    }
}

function Test-DcDns {
    $domain = $script:Ctx.Domain
    if (-not $domain) { return }

    $srvName = "_ldap._tcp.dc._msdcs.$domain"
    $srv = $null
    try {
        $srv = Resolve-DnsName -Name $srvName -Type SRV -ErrorAction Stop
    } catch {
        $srv = $null
    }
    if ($srv -and @($srv).Count -gt 0) {
        $targets = ($srv | ForEach-Object { $_.NameTarget }) -join ', '
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-DNS-001' -Severity 'OK' `
            -Title ("DNS-SRV-Eintrag vorhanden: {0}" -f $srvName) `
            -Evidence ("Ziele: {0}" -f $targets) | Out-Null
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-DNS-001' -Severity 'HIGH' `
            -Title ("DNS-SRV-Eintrag fehlt/nicht aufloesbar: {0}" -f $srvName) `
            -Recommendation 'Check DNS server integrity (DC records in the _msdcs zone). Without SRV records clients cannot find DCs.' `
            -FixCommands @("Resolve-DnsName -Name '$srvName' -Type SRV", "nltest.exe /dsgetdc:$domain /force") | Out-Null
    }

    $dnsSvc = Get-Service -Name 'DNS' -ErrorAction SilentlyContinue
    if ($dnsSvc) {
        if (Get-CommandSafe 'Get-DnsServerForwarder') {
            try {
                $fwd = @(Get-DnsServerForwarder -ErrorAction Stop)
                Save-Raw -Name 'DNS_Forwarders' -Content (($fwd | ForEach-Object { $_.IPAddress }) -join ', ') -SubDir 'Commands' | Out-Null
                if ($fwd.Count -eq 0) {
                    Add-Finding -Category 'ActiveDirectory' -Id 'DC-DNS-002' -Severity 'LOW' `
                        -Title 'DNS forwarder not configured' `
                        -Recommendation 'Configure forwarders (e.g. provider DNS) so external names can be resolved.' | Out-Null
                }
            } catch { }
        }
    }

    # DNS-Ereignisprotokoll (Fehler)
    try {
        $dnsErrors = @(Get-WinEvent -FilterHashtable @{ LogName = 'DNS Server'; Level = 1, 2; StartTime = (Get-Date).AddDays(-1 * $script:CtxEventDays) } -MaxEvents 200 -ErrorAction Stop)
        if ($dnsErrors.Count -gt 0) {
            $sample = ($dnsErrors | Select-Object -First 5 | ForEach-Object { "ID {0}: {1}" -f $_.Id, (Trunc $_.Message 200) }) -join ' | '
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-DNS-003' -Severity 'MEDIUM' `
                -Title ("DNS-Server-Ereignisse mit Fehlern: {0}" -f $dnsErrors.Count) `
                -Detail (Trunc $sample 800) `
                -Recommendation 'Check DNS server events (zone transfer, loading errors, scavenging).' | Out-Null
        }
    } catch { }
}

function Test-DcDatabase {
    $dsaPath = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\NTDS\Parameters' 'DSA Database file'
    $logPath = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\NTDS\Parameters' 'DSA Database log files'
    $evidence = @()
    if ($dsaPath) {
        $evidence += ("NTDS.dit: {0}" -f $dsaPath)
        try {
            $db = Get-Item -LiteralPath $dsaPath -ErrorAction Stop
            $evidence += ("Size: {0} MB" -f [math]::Round($db.Length / 1MB, 1))
            $drive = (Get-Item -LiteralPath (Split-Path $dsaPath -Qualifier)).PSDrive
            $freeGB = [math]::Round($drive.Free / 1GB, 1)
            $evidence += ("Freier Platz auf {0}: {1} GB" -f $drive.Name, $freeGB)
            if ($freeGB -lt 5) {
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-001' -Severity 'CRITICAL' `
                    -Title ("NTDS-Laufwerk {0}: nur {1} GB frei" -f $drive.Name, $freeGB) `
                    -Detail ($evidence -join ' | ') `
                    -Recommendation 'Free up space: without space AD cannot grow, replication stalls and the DC may crash.' | Out-Null
            } else {
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-001' -Severity 'OK' `
                    -Title ("NTDS-Datenbank OK ({0} MB, {1} GB frei)" -f [math]::Round($db.Length / 1MB, 1), $freeGB) `
                    -Evidence ($evidence -join ' | ') | Out-Null
            }
        } catch {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-001' -Severity 'MEDIUM' `
                -Title 'NTDS.dit not readable' -Detail $_.Exception.Message | Out-Null
        }
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-000' -Severity 'SKIPPED' `
            -Title 'NTDS database path not found (not a DC?)' | Out-Null
    }
    if ($logPath) { $evidence += ("Log-Pfad: {0}" -f $logPath) }
    if ($evidence.Count -gt 0) {
        Save-Raw -Name 'AD_NTDS_Paths' -Content ($evidence -join "`r`n") -SubDir 'Commands' | Out-Null
    }

    # Backup Status via repadmin
    if (Get-CommandSafe 'repadmin.exe') {
        $bk = Invoke-Native -FilePath 'repadmin.exe' -Arguments @('/showbackup','*') -TimeoutSec 120
        Save-Raw -Name 'AD_Backup' -Content $bk.Output -SubDir 'Commands' | Out-Null
        if ($bk.Output -match '\d{4}-\d{2}-\d{2}') {
            $dates = @([regex]::Matches($bk.Output, '\d{4}-\d{2}-\d{2}') | ForEach-Object { $_.Value })
            $newest = ($dates | Sort-Object -Descending | Select-Object -First 1)
            $age = [math]::Round(((Get-Date) - [datetime]$newest).TotalDays, 0)
            if ($age -gt 3) {
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-002' -Severity 'HIGH' `
                    -Title ("Letzte AD-Systemzustandssicherung: vor {0} Tagen ({1})" -f $age, $newest) `
                    -Recommendation 'Set up regular system state backups (Windows Server Backup) of the DC - required for restore/repair.' | Out-Null
            } else {
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-002' -Severity 'OK' `
                    -Title ("AD-Backup vorhanden ({0})" -f $newest) | Out-Null
            }
        } else {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-002' -Severity 'MEDIUM' `
                -Title 'No AD system state backup found (repadmin /showbackup)' `
                -Recommendation 'Set up Windows Server Backup with system state on the DCs.' | Out-Null
        }
    }
}

function Test-DcSecurity {
    $findings = @()

    # LDAP-Signierung
    $ldapIntegrity = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\NTDS\Parameters' 'LDAPServerIntegrity' 1
    if ($ldapIntegrity -lt 2) {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-SEC-LDAP' -Severity 'MEDIUM' `
            -Title ("LDAP-Signierung nicht erzwungen (LDAPServerIntegrity={0})" -f $ldapIntegrity) `
            -Recommendation 'Enforce LDAP signing (value 2) - recommended by Microsoft since 2020. Check clients first.' `
            -FixCommands @("Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\NTDS\Parameters' -Name LDAPServerIntegrity -Value 2", 'Restart-Service NTDS') | Out-Null
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-SEC-LDAP' -Severity 'OK' `
            -Title ("LDAP-Signierung erzwungen (LDAPServerIntegrity={0})" -f $ldapIntegrity) | Out-Null
    }

    # LDAP Channel Binding
    $cb = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\NTDS\Parameters' 'LdapEnforceChannelBinding' 0
    if ($cb -lt 2) {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-SEC-LDAPCB' -Severity 'LOW' `
            -Title ("LDAP Channel Binding nicht erzwungen (LdapEnforceChannelBinding={0})" -f $cb) `
            -Recommendation 'Set channel binding to 2 (when supported) after clients are compatible.' | Out-Null
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-SEC-LDAPCB' -Severity 'OK' `
            -Title ("LDAP Channel Binding aktiv (={0})" -f $cb) | Out-Null
    }

    # NTLM-Einschraenkungen
    $ntlmaudit = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0' 'AuditReceivingNTLMTraffic' $null
    $ntlmrestrict = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0' 'RestrictReceivingNTLMTraffic' $null
    Add-Finding -Category 'ActiveDirectory' -Id 'DC-SEC-NTLM' -Severity 'INFO' `
        -Title ("NTLM-Einschraenkung: RestrictReceivingNTLMTraffic={0}, AuditReceivingNTLMTraffic={1}" -f $ntlmrestrict, $ntlmaudit) `
        -Recommendation 'Restrict NTLM step by step (audit first), prefer Kerberos.' | Out-Null

    # SMB-Signatur auf DCs
    $reqSign = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\LanManServer\Parameters' 'RequireSecuritySignature' 0
    if ($reqSign -eq 0) {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-SEC-SMB' -Severity 'LOW' `
            -Title 'SMB signing is not enforced on the server' `
            -Recommendation 'RequireSecuritySignature=1 setzen (Schutz vor Man-in-the-Middle/Relay-Angriffen).' `
            -FixCommands @("Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\LanManServer\Parameters' -Name RequireSecuritySignature -Value 1") | Out-Null
    }

    # Gruppenrichtlinien-Objekte Status
    if (Get-CommandSafe 'Get-GPO') {
        try {
            $gpos = @(Get-GPO -All -ErrorAction Stop)
            $unlinked = @()
            Save-Raw -Name 'AD_GPOs' -Content (($gpos | ForEach-Object { "{0} | {1} | Status: {2}" -f $_.DisplayName, $_.Id, $_.GpoStatus }) -join "`r`n") -SubDir 'Commands' | Out-Null
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-GPO-001' -Severity 'INFO' `
                -Title ("Gruppenrichtlinien: {0} GPOs vorhanden" -f $gpos.Count) `
                -Evidence (Trunc (($gpos | Select-Object -ExpandProperty DisplayName) -join ', ') 600) | Out-Null
        } catch {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-GPO-001' -Severity 'SKIPPED' -Title 'GPOs could not be queried' -Detail $_.Exception.Message | Out-Null
        }
    }
}

function Test-AdAccounts {
    if (-not (Get-AdModuleAvailable)) {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-000' -Severity 'SKIPPED' `
            -Title 'ActiveDirectory module not available (RSAT) - account check skipped' | Out-Null
        return
    }

    # Kennwort-/Sperrichtlinie
    try {
        $pol = Get-ADDefaultDomainPasswordPolicy -ErrorAction Stop
        $minLen = $pol.MinPasswordLength
        $maxAge = $pol.MaxPasswordAge
        $lockout = $pol.LockoutThreshold
        $detail = ("Mindestlaenge: {0} | Gueltigkeit: {1} | Sperrschwelle: {2} | Sperrdauer: {3}" -f $minLen, $maxAge, $lockout, $pol.LockoutDuration)
        Save-Raw -Name 'AD_PasswordPolicy' -Content $detail -SubDir 'Commands' | Out-Null

        if ($minLen -lt 12) {
            Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-POL' -Severity 'MEDIUM' `
                -Title ("Kennwortlaenge nur {0} Zeichen" -f $minLen) `
                -Detail $detail `
                -Recommendation 'Increase minimum password length to >= 12 characters (Microsoft standard: 14+).' `
                -FixCommands @('Set-ADDefaultDomainPasswordPolicy -Identity (Get-ADDomain).DNSRoot -MinPasswordLength 14') | Out-Null
        } elseif ($lockout -eq 0) {
            Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-POL' -Severity 'MEDIUM' `
                -Title 'No account lockout configured (LockoutThreshold = 0)' `
                -Detail $detail `
                -Recommendation 'Enable a lockout threshold (e.g. 5-10 failed attempts), otherwise brute force is possible.' | Out-Null
        } else {
            Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-POL' -Severity 'OK' `
                -Title ("Kennwortrichtlinie OK (Mindestlaenge {0}, Sperrschwelle {1})" -f $minLen, $lockout) `
                -Detail $detail | Out-Null
        }
    } catch {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-POL' -Severity 'SKIPPED' -Title 'Password policy cannot be queried' -Detail $_.Exception.Message | Out-Null
    }

    if ($script:CtxQuick) {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-STALE' -Severity 'SKIPPED' `
            -Title 'Account inactivity check skipped in quick mode' | Out-Null
        return
    }

    # Inaktive Konten
    try {
        $staleUsers = @(Search-ADAccount -AccountInactive -TimeSpan 90.00:00:00 -UsersOnly -ErrorAction Stop)
        $staleComputers = @(Search-ADAccount -AccountInactive -TimeSpan 90.00:00:00 -ComputersOnly -ErrorAction Stop)
        $uCount = $staleUsers.Count
        $cCount = $staleComputers.Count
        if ($uCount -gt 0 -or $cCount -gt 0) {
            Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-STALE' -Severity 'LOW' `
                -Title ("Inaktive Konten (>90 Tage): {0} Benutzer, {1} Computer" -f $uCount, $cCount) `
                -Evidence (Trunc (($staleUsers | Select-Object -First 10 | ForEach-Object { $_.SamAccountName }) -join ', ') 400) `
                -Recommendation 'Check inactive accounts and disable/delete them (reduces attack surface).' | Out-Null
        } else {
            Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-STALE' -Severity 'OK' `
                -Title 'No inactive accounts (> 90 days)' | Out-Null
        }
    } catch {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-STALE' -Severity 'SKIPPED' -Title 'Inactive accounts cannot be queried' -Detail $_.Exception.Message | Out-Null
    }
}

function Invoke-AdChecks {
    Invoke-Check -Category 'ActiveDirectory' -Name 'Domain Join / Secure Channel' -Script { Test-DomainJoin }
    if ($script:Ctx.IsDomainController) {
        Write-Log 'Domain controller detected - running DC checks.' 'INFO'
        Invoke-Check -Category 'ActiveDirectory' -Name 'DC Services' -Script { Test-DcServices }
        Invoke-Check -Category 'ActiveDirectory' -Name 'FSMO Roles & Time' -Script { Test-DcFsmo }
        Invoke-Check -Category 'ActiveDirectory' -Name 'AD-Replikation' -Script { Test-DcReplication }
        Invoke-Check -Category 'ActiveDirectory' -Name 'dcdiag Diagnose' -Script { Test-DcDiag }
        Invoke-Check -Category 'ActiveDirectory' -Name 'SYSVOL/NETLOGON Shares' -Script { Test-DcShares }
        Invoke-Check -Category 'ActiveDirectory' -Name 'AD-DNS' -Script { Test-DcDns }
        Invoke-Check -Category 'ActiveDirectory' -Name 'NTDS Database & Backup' -Script { Test-DcDatabase }
        Invoke-Check -Category 'ActiveDirectory' -Name 'DC Security Settings' -Script { Test-DcSecurity }
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-GATE' -Severity 'INFO' `
            -Title 'No domain controller - DC-specific checks skipped' `
            -Detail ("Role: {0}" -f $script:Ctx.DomainRoleName) | Out-Null
    }
    Invoke-Check -Category 'ActiveDirectory' -Name 'Accounts & Policies' -Script { Test-AdAccounts }
}
