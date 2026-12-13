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
            -Title 'Rechner ist kein Domänenmitglied (Arbeitsgruppe)' `
            -Detail ("Domäne/Gruppe: {0}" -f $script:Ctx.Domain) `
            -Recommendation 'Domänenspezifische Pruefungen werden uebersprungen.' | Out-Null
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
            -Title 'Sicherer Kanal zur Domäne ist intakt (Secure Channel)' | Out-Null
    } elseif ($sc -eq $false) {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-JOIN-001' -Severity 'CRITICAL' `
            -Title 'Sicherer Kanal zur Domäne ist BESCHAEDIGT' `
            -Detail 'Computerkonto-Passwort stimmt nicht mehr mit dem DC ueberein. Anmeldungen/RDP koennen fehlschlagen.' `
            -Recommendation 'Secure Channel reparieren oder Rechner neu der Domäne beitreten.' `
            -FixCommands @('Test-ComputerSecureChannel -Repair -Credential (Get-Credential)', 'Reset-ComputerMachinePassword -Server <DC> -Credential (Get-Credential)') | Out-Null
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-JOIN-001' -Severity 'MEDIUM' `
            -Title 'Secure-Channel-Test nicht ausfuehrbar' `
            -Detail 'Test-ComputerSecureChannel meldete einen Fehler - Ergebnis unbekannt.' `
            -Recommendation 'Manuell pruefen: Test-ComputerSecureChannel -Verbose' | Out-Null
    }

    # Anmeldeserver / DC-Erreichbarkeit
    $nl = Invoke-Native -FilePath 'nltest.exe' -Arguments @('/dsgetdc:', $script:Ctx.Domain) -TimeoutSec 30
    Save-Raw -Name 'AD_Nltest_dsgetdc' -Content $nl.Output -SubDir 'Commands' | Out-Null
    if ($nl.ExitCode -eq 0) {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-JOIN-002' -Severity 'OK' `
            -Title 'Domänencontroller-Erreichbarkeit OK (nltest /dsgetdc)' `
            -Evidence (Trunc $nl.Output 400) | Out-Null
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-JOIN-002' -Severity 'HIGH' `
            -Title 'Kein Domänencontroller erreichbar (nltest /dsgetdc schlaegt fehl)' `
            -Evidence (Trunc ($nl.Output + ' ' + $nl.Error) 400) `
            -Recommendation 'DNS-Konfiguration, Netzwerk und DC-Verfuegbarkeit pruefen.' `
            -FixCommands @("nltest.exe /dsgetdc:$($script:Ctx.Domain) /force", "Resolve-DnsName -Name '_ldap._tcp.dc._msdcs.$($script:Ctx.Domain)' -Type SRV") | Out-Null
    }
}

function Test-DcServices {
    $required = @(
        @{ Name = 'NTDS';        Desc = 'Active Directory Domänendienste' },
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
                    -Title 'DNS-Server-Dienst ist auf dem DC nicht installiert' `
                    -Recommendation 'Fuer AD ist ein DNS-Server erforderlich (integrierte AD-DNS). DNS-Rolle installieren oder externen DNS-Server dokumentieren.' | Out-Null
            }
            continue
        }
        if ($svc.Status -ne 'Running') {
            Add-Finding -Category 'ActiveDirectory' -Id ("DC-SVC-{0}" -f $s.Name) -Severity 'CRITICAL' `
                -Title ("DC-Dienst nicht aktiv: {0} ({1})" -f $s.Desc, $s.Name) `
                -Detail ("Status: {0} | Starttyp: {1}" -f $svc.Status, $svc.StartType) `
                -Recommendation 'Dienst sofort starten - ohne diesen Dienst funktionieren Anmeldung/Replikation nicht.' `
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
            -Title 'FSMO-Rollen konnten nicht ermittelt werden (netdom/AD-Modul fehlt)' | Out-Null
        return
    }

    $pdcLine = $fsmo | Where-Object { $_ -match 'PDC' }
    $isLocalPdc = ($pdcLine -match $env:COMPUTERNAME)
    Add-Finding -Category 'ActiveDirectory' -Id 'DC-FSMO-001' -Severity 'INFO' `
        -Title ('FSMO-Rollen: ' + ($fsmo -join ' | ')) `
        -Evidence ("PDC-Emulator-Rolle auf diesem Rechner: {0}" -f $isLocalPdc) `
        -Recommendation 'Pruefen, dass alle FSMO-Rollen auf erreichbaren DCs liegen (keine "tote" Rolle).' | Out-Null

    # PDC = Zeitquelle?
    if ($isLocalPdc) {
        $cfg = Invoke-Native -FilePath 'w32tm.exe' -Arguments @('/query','/configuration') -TimeoutSec 20
        if ($cfg.Output -match 'Type:\s*NT5DS') {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-FSMO-002' -Severity 'MEDIUM' `
                -Title 'PDC-Emulator synchronisiert nicht gegen eine externe Zeitquelle' `
                -Detail 'Der PDC-Emulator ist die Zeitquelle der gesamten Domäne. Type ist NT5DS (Domänenhierarchie), sollte aber NTP/extern sein.' `
                -Recommendation 'Externe NTP-Quelle auf dem PDC-Emulator konfigurieren.' `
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
                -Recommendation 'Replikationsfehler sofort klaeren (RPC-Ports, DNS, DC-Erreichbarkeit). Details: repadmin /showrepl * /csv' `
                -FixCommands @('repadmin.exe /replsummary', 'repadmin.exe /showrepl * /verbose', 'repadmin.exe /syncall /AdeP') | Out-Null
        } else {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-REPL-001' -Severity 'OK' `
                -Title 'AD-Replikation: keine Fehler in repadmin /replsummary' | Out-Null
        }

        $showrepl = Invoke-Native -FilePath 'repadmin.exe' -Arguments @('/showrepl','*','/verbose') -TimeoutSec 120
        Save-Raw -Name 'AD_ShowRepl' -Content $showrepl.Output -SubDir 'Commands' -TruncateChars 400000 | Out-Null
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-REPL-000' -Severity 'SKIPPED' `
            -Title 'repadmin.exe nicht verfuegbar - Replikationspruefung uebersprungen' | Out-Null
    }

    if (Get-AdModuleAvailable) {
        try {
            $fails = @(Get-ADReplicationFailure -Target $env:COMPUTERNAME -Scope Domain -ErrorAction Stop)
            if ($fails.Count -gt 0) {
                $detail = ($fails | ForEach-Object { "{0}: {1} ({2})" -f $_.Partner, $_.FailureType, $_.LastError }) -join ' | '
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-REPL-002' -Severity 'CRITICAL' `
                    -Title ("Get-ADReplicationFailure meldet {0} Fehler" -f $fails.Count) `
                    -Detail (Trunc $detail 700) `
                    -Recommendation 'Replikationspartner und Fehlercode pruefen.' | Out-Null
            } else {
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-REPL-002' -Severity 'OK' `
                    -Title 'Keine AD-Replikationsfehler (Get-ADReplicationFailure)' | Out-Null
            }
        } catch {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-REPL-002' -Severity 'SKIPPED' `
                -Title 'AD-Replikationsfehler konnten nicht abgefragt werden' -Detail $_.Exception.Message | Out-Null
        }
    }
}

function Test-DcDiag {
    if (-not (Get-CommandSafe 'dcdiag.exe')) {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-DIAG-000' -Severity 'SKIPPED' `
            -Title 'dcdiag.exe nicht verfuegbar - DC-Diagnose uebersprungen' | Out-Null
        return
    }
    Write-Log 'dcdiag wird ausgefuehrt (kann etwas dauern) ...' 'INFO'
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
            -Title 'dcdiag: keine fehlgeschlagenen Tests' | Out-Null
    } elseif ($failedTests.Count -gt 0) {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-DIAG-001' -Severity 'HIGH' `
            -Title ("dcdiag: fehlgeschlagene Tests: {0}" -f ($failedTests -join ', ')) `
            -Detail (Trunc $out 900) `
            -Recommendation 'Fehlgeschlagene Tests einzeln analysieren: dcdiag /test:<Name> /v. Haeufig: DNS, SysVolCheck, Services, Advertising.' `
            -FixCommands @(("dcdiag.exe /test:{0} /v" -f ($failedTests -join ' /test:'))) | Out-Null
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-DIAG-001' -Severity 'MEDIUM' `
            -Title 'dcdiag: Ergebnis unvollstaendig (Timeout)' `
            -Detail (Trunc $out 600) `
            -Recommendation 'dcdiag manuell ausfuehren: dcdiag /c /v' | Out-Null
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
                -Recommendation ("Ohne {0} koennen Gruppenrichtlinien/Anmeldeskripte nicht geladen werden. DFS-R-Replikation und Freigaben pruefen." -f $req) | Out-Null
        }
    }

    # GPT.ini / SYSVOL-Zugriff testen
    $sysvolPath = "\\$($script:Ctx.Hostname)\SYSVOL"
    try {
        $gpos = @(Get-ChildItem -Path (Join-Path $sysvolPath "$($script:Ctx.Domain)\Policies") -Directory -ErrorAction Stop)
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-SHARE-GPT' -Severity 'OK' `
            -Title ("SYSVOL zugreifbar, {0} GPO-Ordner gefunden" -f $gpos.Count) | Out-Null
    } catch {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-SHARE-GPT' -Severity 'HIGH' `
            -Title 'SYSVOL nicht zugreifbar (Gruppenrichtlinien-Ordner fehlen)' `
            -Detail $_.Exception.Message `
            -Recommendation 'DFS-R/FRS-Replikation und Berechtigungen der SYSVOL-Freigabe pruefen.' | Out-Null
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
            -Recommendation 'DNS-Server-Integrität pruefen (DC-Eintraege in _msdcs-Zone). Ohne SRV-Eintrage finden Clients keine DCs.' `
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
                        -Title 'DNS-Forwarder nicht konfiguriert' `
                        -Recommendation 'Forwarder (z.B. Provider-DNS) konfigurieren, damit externe Namen aufloesbar sind.' | Out-Null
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
                -Recommendation 'DNS-Server-Ereignisse pruefen (Zonentransfer, Ladefehler, Scavenging).' | Out-Null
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
            $evidence += ("Groesse: {0} MB" -f [math]::Round($db.Length / 1MB, 1))
            $drive = (Get-Item -LiteralPath (Split-Path $dsaPath -Qualifier)).PSDrive
            $freeGB = [math]::Round($drive.Free / 1GB, 1)
            $evidence += ("Freier Platz auf {0}: {1} GB" -f $drive.Name, $freeGB)
            if ($freeGB -lt 5) {
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-001' -Severity 'CRITICAL' `
                    -Title ("NTDS-Laufwerk {0}: nur {1} GB frei" -f $drive.Name, $freeGB) `
                    -Detail ($evidence -join ' | ') `
                    -Recommendation 'Speicher freigeben: OHNE Platz kann das AD wachsen, die Replikation stocken und der DC abstuerzen.' | Out-Null
            } else {
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-001' -Severity 'OK' `
                    -Title ("NTDS-Datenbank OK ({0} MB, {1} GB frei)" -f [math]::Round($db.Length / 1MB, 1), $freeGB) `
                    -Evidence ($evidence -join ' | ') | Out-Null
            }
        } catch {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-001' -Severity 'MEDIUM' `
                -Title 'NTDS.dit nicht lesbar' -Detail $_.Exception.Message | Out-Null
        }
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-000' -Severity 'SKIPPED' `
            -Title 'NTDS-Datenbankpfad nicht gefunden (kein DC?)' | Out-Null
    }
    if ($logPath) { $evidence += ("Log-Pfad: {0}" -f $logPath) }
    if ($evidence.Count -gt 0) {
        Save-Raw -Name 'AD_NTDS_Paths' -Content ($evidence -join "`r`n") -SubDir 'Commands' | Out-Null
    }

    # Backup-Status via repadmin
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
                    -Recommendation 'Regelmaessige Systemzustandssicherung (Windows Server Backup) des DC einrichten - Voraussetzung fuer Restore/Reparatur.' | Out-Null
            } else {
                Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-002' -Severity 'OK' `
                    -Title ("AD-Backup vorhanden ({0})" -f $newest) | Out-Null
            }
        } else {
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-DB-002' -Severity 'MEDIUM' `
                -Title 'Keine AD-Systemzustandssicherung gefunden (repadmin /showbackup)' `
                -Recommendation 'Windows Server Backup mit Systemzustand auf DCs einrichten.' | Out-Null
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
            -Recommendation 'LDAP-Signierung erzwingen (Value 2) - Microsoft empfiehlt dies seit 2020. Vorher Clients pruefen.' `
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
            -Recommendation 'Channel Binding auf 2 setzen (Wenn unterstuetzt), nachdem Clients kompatibel sind.' | Out-Null
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-SEC-LDAPCB' -Severity 'OK' `
            -Title ("LDAP Channel Binding aktiv (={0})" -f $cb) | Out-Null
    }

    # NTLM-Einschraenkungen
    $ntlmaudit = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0' 'AuditReceivingNTLMTraffic' $null
    $ntlmrestrict = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0' 'RestrictReceivingNTLMTraffic' $null
    Add-Finding -Category 'ActiveDirectory' -Id 'DC-SEC-NTLM' -Severity 'INFO' `
        -Title ("NTLM-Einschraenkung: RestrictReceivingNTLMTraffic={0}, AuditReceivingNTLMTraffic={1}" -f $ntlmrestrict, $ntlmaudit) `
        -Recommendation 'NTLM schrittweise einschraenken (Audit zuerst), Kerberos bevorzugen.' | Out-Null

    # SMB-Signatur auf DCs
    $reqSign = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\LanManServer\Parameters' 'RequireSecuritySignature' 0
    if ($reqSign -eq 0) {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-SEC-SMB' -Severity 'LOW' `
            -Title 'SMB-Signierung wird auf dem Server nicht erzwungen' `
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
            Add-Finding -Category 'ActiveDirectory' -Id 'DC-GPO-001' -Severity 'SKIPPED' -Title 'GPOs konnten nicht abgefragt werden' -Detail $_.Exception.Message | Out-Null
        }
    }
}

function Test-AdAccounts {
    if (-not (Get-AdModuleAvailable)) {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-000' -Severity 'SKIPPED' `
            -Title 'ActiveDirectory-Modul nicht verfuegbar (RSAT) - Kontopruefung uebersprungen' | Out-Null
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
                -Recommendation 'Mindestkennwortlaenge auf >= 12 Zeichen erhöhen (Microsoft-Standard: 14+).' `
                -FixCommands @('Set-ADDefaultDomainPasswordPolicy -Identity (Get-ADDomain).DNSRoot -MinPasswordLength 14') | Out-Null
        } elseif ($lockout -eq 0) {
            Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-POL' -Severity 'MEDIUM' `
                -Title 'Keine Kontosperrung konfiguriert (LockoutThreshold = 0)' `
                -Detail $detail `
                -Recommendation 'Sperrschwelle aktivieren (z.B. 5-10 Fehlversuche), sonst ist Brute-Force moeglich.' | Out-Null
        } else {
            Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-POL' -Severity 'OK' `
                -Title ("Kennwortrichtlinie OK (Mindestlaenge {0}, Sperrschwelle {1})" -f $minLen, $lockout) `
                -Detail $detail | Out-Null
        }
    } catch {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-POL' -Severity 'SKIPPED' -Title 'Kennwortrichtlinie nicht abfragbar' -Detail $_.Exception.Message | Out-Null
    }

    if ($script:CtxQuick) {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-STALE' -Severity 'SKIPPED' `
            -Title 'Konto-Inaktivitaetspruefung im Schnellmodus uebersprungen' | Out-Null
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
                -Recommendation 'Inaktive Konten pruefen und deaktivieren/loeschen (Reduziert Angriffsflaeche).' | Out-Null
        } else {
            Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-STALE' -Severity 'OK' `
                -Title 'Keine inaktiven Konten (>90 Tage)' | Out-Null
        }
    } catch {
        Add-Finding -Category 'ActiveDirectory' -Id 'AD-ACC-STALE' -Severity 'SKIPPED' -Title 'Inaktive Konten nicht abfragbar' -Detail $_.Exception.Message | Out-Null
    }
}

function Invoke-AdChecks {
    Invoke-Check -Category 'ActiveDirectory' -Name 'Domänenbeitritt / Secure Channel' -Script { Test-DomainJoin }
    if ($script:Ctx.IsDomainController) {
        Write-Log 'Domänencontroller erkannt - DC-Pruefungen werden ausgefuehrt.' 'INFO'
        Invoke-Check -Category 'ActiveDirectory' -Name 'DC-Dienste' -Script { Test-DcServices }
        Invoke-Check -Category 'ActiveDirectory' -Name 'FSMO-Rollen & Zeit' -Script { Test-DcFsmo }
        Invoke-Check -Category 'ActiveDirectory' -Name 'AD-Replikation' -Script { Test-DcReplication }
        Invoke-Check -Category 'ActiveDirectory' -Name 'dcdiag Diagnose' -Script { Test-DcDiag }
        Invoke-Check -Category 'ActiveDirectory' -Name 'SYSVOL/NETLOGON-Freigaben' -Script { Test-DcShares }
        Invoke-Check -Category 'ActiveDirectory' -Name 'AD-DNS' -Script { Test-DcDns }
        Invoke-Check -Category 'ActiveDirectory' -Name 'NTDS-Datenbank & Backup' -Script { Test-DcDatabase }
        Invoke-Check -Category 'ActiveDirectory' -Name 'DC-Sicherheitseinstellungen' -Script { Test-DcSecurity }
    } else {
        Add-Finding -Category 'ActiveDirectory' -Id 'DC-GATE' -Severity 'INFO' `
            -Title 'Kein Domänencontroller - DC-spezifische Pruefungen uebersprungen' `
            -Detail ("Rolle: {0}" -f $script:Ctx.DomainRoleName) | Out-Null
    }
    Invoke-Check -Category 'ActiveDirectory' -Name 'Konten & Richtlinien' -Script { Test-AdAccounts }
}
