# ============================================================================
#  LuxLens - Checks.Network.ps1
#  IP-Konfiguration, DNS, Firewall, SMB, Ports, Proxy, TCP-Einstellungen
# ============================================================================

function Test-NetworkConfig {
    $lines = @()
    try {
        $adapters = @(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -ne 'Not Present' })
        foreach ($a in $adapters) {
            $ip = Get-NetIPConfiguration -InterfaceIndex $a.ifIndex -ErrorAction SilentlyContinue
            $dns = @($ip.DNSServer | Where-Object { $_.AddressFamily -eq 2 } | ForEach-Object { $_.ServerAddresses }) -join ', '
            $gw = @($ip.IPv4DefaultGateway | ForEach-Object { $_.NextHop }) -join ', '
            $ipText = @($ip.IPv4Address | ForEach-Object { $_.IPAddress }) -join ', '
            $lines += ("{0} | Status: {1} | Link: {2} | MAC: {3} | IP: {4} | GW: {5} | DNS: {6}" -f $a.Name, $a.Status, $a.LinkSpeed, $a.MacAddress, $ipText, $gw, $dns)

            if ($a.Status -ne 'Up' -and $adapters.Count -gt 1) {
                Add-Finding -Category 'Network' -Id ("NET-NIC-{0}" -f ($a.Name -replace '\W','_')) -Severity 'MEDIUM' `
                    -Title ("Netzwerkadapter nicht verbunden: {0}" -f $a.Name) `
                    -Detail ("Status: {0} | LinkSpeed: {1}" -f $a.Status, $a.LinkSpeed) `
                    -Recommendation 'Kabel/Switch-Port/VLAN pruefen, wenn der Adapter benoetigt wird.' | Out-Null
            }
        }
        Save-Raw -Name 'Network_Adapters' -Content ($lines -join "`r`n") -SubDir 'Commands' | Out-Null

        Add-Finding -Category 'Network' -Id 'NET-CFG-001' -Severity 'INFO' `
            -Title ("Netzwerkadapter: {0} (aktiv: {1})" -f $adapters.Count, @($adapters | Where-Object { $_.Status -eq 'Up' }).Count) `
            -Evidence (Trunc ($lines -join ' | ') 800) | Out-Null

        # Mehrere Default-Gateways?
        $gws = @($lines | ForEach-Object { if ($_ -match 'GW: ([^|]+)') { $Matches[1].Trim() } } | Where-Object { $_ -and $_ -ne '' } | Select-Object -Unique)
        if ($gws.Count -gt 1) {
            Add-Finding -Category 'Network' -Id 'NET-CFG-002' -Severity 'MEDIUM' `
                -Title ("Mehrere Default-Gateways konfiguriert: {0}" -f ($gws -join ', ')) `
                -Recommendation 'Nur EIN Default-Gateway pro System (weitere Routen statisch eintragen) - sonst Routingprobleme.' | Out-Null
        }
    } catch {
        Add-Finding -Category 'Network' -Id 'NET-CFG-000' -Severity 'SKIPPED' -Title 'Netzwerkkonfiguration nicht abfragbar' -Detail $_.Exception.Message | Out-Null
    }

    # DNS-Server
    try {
        $dnsServers = @()
        Get-NetIPConfiguration -ErrorAction SilentlyContinue | ForEach-Object {
            $dnsServers += @($_.DNSServer | Where-Object { $_.AddressFamily -eq 2 } | ForEach-Object { $_.ServerAddresses })
        }
        $dnsServers = @($dnsServers | Select-Object -Unique)
        if ($dnsServers.Count -eq 0) {
            Add-Finding -Category 'Network' -Id 'NET-DNS-001' -Severity 'HIGH' `
                -Title 'Keine DNS-Server konfiguriert' `
                -Recommendation 'DNS-Server eintragen (in Domänen: interner DC/DNS, KEIN externer DNS direkt am Client).' | Out-Null
        } elseif ($script:Ctx.PartOfDomain) {
            $nonDomainDns = @($dnsServers | Where-Object { $_ -notmatch '^(10\.|172\.(1[6-9]|2[0-9]|3[01])\.|192\.168\.)' })
            $info = "DNS-Server: " + ($dnsServers -join ', ')
            if ($nonDomainDns.Count -gt 0 -and $dnsServers.Count -gt 1) {
                Add-Finding -Category 'Network' -Id 'NET-DNS-001' -Severity 'MEDIUM' `
                    -Title 'DNS-Mix aus internen und externen DNS-Servern' `
                    -Detail $info `
                    -Recommendation 'In Domänen NUR interne DNS-Server eintragen (Forwarder im DNS-Server konfigurieren). Externe DNS-Eintraege verursachen Anmelde-/GPO-Probleme.' | Out-Null
            } else {
                Add-Finding -Category 'Network' -Id 'NET-DNS-001' -Severity 'OK' `
                    -Title ("DNS-Konfiguration: {0}" -f ($dnsServers -join ', ')) | Out-Null
            }
        } else {
            Add-Finding -Category 'Network' -Id 'NET-DNS-001' -Severity 'OK' `
                -Title ("DNS-Server: {0}" -f ($dnsServers -join ', ')) | Out-Null
        }

        # DNS-Aufloesung testen
        $r1 = $null
        try { $r1 = Resolve-DnsName -Name $env:COMPUTERNAME -ErrorAction Stop } catch { }
        if (-not $r1) {
            Add-Finding -Category 'Network' -Id 'NET-DNS-002' -Severity 'MEDIUM' `
                -Title 'Eigener Hostname ist per DNS nicht aufloesbar' `
                -Recommendation 'DNS-Registrierung pruefen (ipconfig /registerdns), Forward-/Reverse-Lookup-Zonen pruefen.' `
                -FixCommands @('ipconfig.exe /registerdns', "Resolve-DnsName -Name $env:COMPUTERNAME") | Out-Null
        }
    } catch { }

    # Routentabelle & ipconfig sichern
    Invoke-External -Name 'ipconfig_all' -FilePath 'ipconfig.exe' -Arguments @('/all') -TimeoutSec 30 | Out-Null
    Invoke-External -Name 'route_print' -FilePath 'route.exe' -Arguments @('print') -TimeoutSec 30 | Out-Null
}

function Test-Firewall {
    try {
        $profiles = @(Get-NetFirewallProfile -ErrorAction Stop)
        foreach ($p in $profiles) {
            if ($p.Enabled -ne $true) {
                Add-Finding -Category 'Network' -Id ("NET-FW-{0}" -f $p.Name) -Severity 'HIGH' `
                    -Title ("Windows-Firewall deaktiviert: Profil {0}" -f $p.Name) `
                    -Recommendation 'Firewall aktivieren - Schutz vor lateraler Bewegung und unautorisierten Diensten.' `
                    -FixCommands @(("Set-NetFirewallProfile -Name {0} -Enabled True" -f $p.Name)) | Out-Null
            } else {
                $block = if ($p.DefaultInboundAction -eq 'Block') { 'OK' } else { 'WARN' }
                if ($block -eq 'WARN') {
                    Add-Finding -Category 'Network' -Id ("NET-FW-{0}" -f $p.Name) -Severity 'MEDIUM' `
                        -Title ("Firewall-Profil {0}: eingehend standardmaessig NICHT blockiert" -f $p.Name) `
                        -FixCommands @(("Set-NetFirewallProfile -Name {0} -DefaultInboundAction Block" -f $p.Name)) | Out-Null
                } else {
                    Add-Finding -Category 'Network' -Id ("NET-FW-{0}" -f $p.Name) -Severity 'OK' `
                        -Title ("Firewall-Profil {0} aktiv (eingehend blockiert)" -f $p.Name) | Out-Null
                }
            }
        }
        $rules = @(Get-NetFirewallRule -Enabled True -Direction Inbound -Action Allow -ErrorAction SilentlyContinue)
        Save-Raw -Name 'Firewall_AllowRules' -Content (($rules | ForEach-Object { "{0} | {1} | {2}" -f $_.DisplayName, $_.Profile, $_.Group }) -join "`r`n") -SubDir 'Commands' -TruncateChars 120000 | Out-Null
        Add-Finding -Category 'Network' -Id 'NET-FW-RULES' -Severity 'INFO' `
            -Title ("Aktivierte eingehende Erlaubnis-Regeln: {0}" -f $rules.Count) `
            -Recommendation 'Regelliste in Rohdaten pruefen - unnötige Freigaben entfernen.' | Out-Null
    } catch {
        Add-Finding -Category 'Network' -Id 'NET-FW-000' -Severity 'SKIPPED' -Title 'Firewall-Konfiguration nicht abfragbar' -Detail $_.Exception.Message | Out-Null
    }
}

function Test-SmbSettings {
    try {
        $cfg = Get-SmbServerConfiguration -ErrorAction Stop
        if ($cfg.EnableSMB1Protocol) {
            Add-Finding -Category 'Network' -Id 'NET-SMB1' -Severity 'CRITICAL' `
                -Title 'SMBv1 ist AKTIVIERT (veraltet und unsicher!)' `
                -Recommendation 'SMBv1 deaktivieren (WannaCry/EternalBlue). Voraussetzung: keine alten Geraete/Clients.' `
                -FixCommands @('Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force', 'Disable-WindowsOptionalFeature -Online -FeatureName SMB1Protocol -NoRestart') | Out-Null
        } else {
            Add-Finding -Category 'Network' -Id 'NET-SMB1' -Severity 'OK' -Title 'SMBv1 ist deaktiviert' | Out-Null
        }

        if (-not $cfg.RequireSecuritySignature) {
            Add-Finding -Category 'Network' -Id 'NET-SMBSIGN' -Severity 'MEDIUM' `
                -Title 'SMB-Signierung wird nicht erzwungen' `
                -Recommendation 'RequireSecuritySignature aktivieren (Schutz vor SMB-Relay/Man-in-the-Middle).' `
                -FixCommands @('Set-SmbServerConfiguration -RequireSecuritySignature $true -Force') | Out-Null
        } else {
            Add-Finding -Category 'Network' -Id 'NET-SMBSIGN' -Severity 'OK' -Title 'SMB-Signierung wird erzwungen' | Out-Null
        }
    } catch {
        Add-Finding -Category 'Network' -Id 'NET-SMB-000' -Severity 'SKIPPED' -Title 'SMB-Konfiguration nicht abfragbar' -Detail $_.Exception.Message | Out-Null
    }

    # SMBv1 Client-Seite
    $clientSmb1 = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanWorkstation\Parameters' 'AllowInsecureGuestAuth' 0
    $mrxsmb1 = Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Services\mrxsmb10'
    if ($mrxsmb1) {
        $start = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Services\mrxsmb10' 'Start' 4
        if ($start -lt 4) {
            Add-Finding -Category 'Network' -Id 'NET-SMB1C' -Severity 'HIGH' `
                -Title 'SMBv1-Client-Treiber (mrxsmb10) ist aktiv' `
                -Recommendation 'SMBv1-Client deaktivieren (Start=4), falls keine Altgeraete vorhanden sind.' | Out-Null
        }
    }
}

function Test-ListeningPorts {
    try {
        $listeners = @(Get-NetTCPConnection -State Listen -ErrorAction Stop)
    } catch {
        $r = Invoke-Native -FilePath 'netstat.exe' -Arguments @('-ano') -TimeoutSec 40
        Save-Raw -Name 'netstat_ano' -Content $r.Output -SubDir 'Commands' | Out-Null
        return
    }
    $rows = @()
    foreach ($l in $listeners) {
        $procName = ''
        try { $procName = (Get-Process -Id $l.OwningProcess -ErrorAction SilentlyContinue).ProcessName } catch { }
        $rows += ("{0}:{1} | {2} | PID {3} | {4}" -f $l.LocalAddress, $l.LocalPort, $l.State, $l.OwningProcess, $procName)
    }
    Save-Raw -Name 'Listening_Ports' -Content (($rows | Sort-Object) -join "`r`n") -SubDir 'Commands' -TruncateChars 150000 | Out-Null

    $notable = @{ 3389 = 'RDP'; 445 = 'SMB'; 1433 = 'SQL Server'; 3306 = 'MySQL'; 5432 = 'PostgreSQL'; 40000 = 'SAP Service Layer'; 40001 = 'SAP Service Layer Admin'; 8080 = 'B1i/HTTP-Proxy'; 8443 = 'B1i HTTPS'; 80 = 'HTTP'; 443 = 'HTTPS'; 25 = 'SMTP'; 53 = 'DNS'; 88 = 'Kerberos'; 389 = 'LDAP'; 636 = 'LDAPS'; 3268 = 'Global Catalog'; 5985 = 'WinRM'; 5986 = 'WinRM HTTPS' }
    $found = @()
    foreach ($p in $notable.Keys) {
        $hit = @($listeners | Where-Object { $_.LocalPort -eq $p })
        if ($hit.Count -gt 0) { $found += ("{0} ({1})" -f $notable[$p], $p) }
    }
    Add-Finding -Category 'Network' -Id 'NET-PORT-001' -Severity 'INFO' `
        -Title ("Lauschende Ports gesamt: {0} | Wichtige: {1}" -f $listeners.Count, ($found -join ', ')) `
        -Recommendation 'Vollstaendige Portliste in Rohdaten (Listening_Ports.txt) auf unnoetige Dienste pruefen.' | Out-Null

    # Ungewoehnliche Ports (sehr breit offene Listener)
    $open = @($listeners | Where-Object { $_.LocalAddress -eq '0.0.0.0' -or $_.LocalAddress -eq '::' })
    if ($open.Count -gt 30) {
        Add-Finding -Category 'Network' -Id 'NET-PORT-002' -Severity 'LOW' `
            -Title ("Viele Listener auf allen Schnittstellen (0.0.0.0): {0}" -f $open.Count) `
            -Recommendation 'Dienste auf notwendige Schnittstellen begrenzen und ungenutzte Dienste deaktivieren.' | Out-Null
    }
}

function Test-ProxySettings {
    $winhttp = Invoke-Native -FilePath 'netsh.exe' -Arguments @('winhttp','show','proxy') -TimeoutSec 30
    Save-Raw -Name 'Proxy_WinHTTP' -Content $winhttp.Output -SubDir 'Commands' | Out-Null
    $ieProxy = Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' 'ProxyServer' ''
    $ieEnable = Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' 'ProxyEnable' 0

    $detail = "WinHTTP: {0} | IE-Proxy (Benutzer): {1} (aktiv: {2})" -f (Trunc $winhttp.Output 200), $ieProxy, $ieEnable
    if ($winhttp.Output -match 'Proxyserver\s*:\s*(\S+)' -or $ieEnable -eq 1) {
        Add-Finding -Category 'Network' -Id 'NET-PROXY-001' -Severity 'INFO' `
            -Title 'Proxyserver ist konfiguriert' `
            -Evidence (Trunc $detail 500) `
            -Recommendation 'Proxy-Einstellungen dokumentieren - falsche Proxies blockieren Windows Update/SAP-Downloads.' | Out-Null
    } else {
        Add-Finding -Category 'Network' -Id 'NET-PROXY-001' -Severity 'OK' -Title 'Kein Proxy konfiguriert (direkter Zugriff)' | Out-Null
    }
}

function Test-TcpSettings {
    $r = Invoke-Native -FilePath 'netsh.exe' -Arguments @('int','tcp','show','global') -TimeoutSec 30
    Save-Raw -Name 'TCP_GlobalSettings' -Content $r.Output -SubDir 'Commands' | Out-Null
    if ($r.Output -match 'Empfangsfenster-Autotuning.*Deaktiviert|Receive Window Auto-Tuning.*Disabled') {
        Add-Finding -Category 'Network' -Id 'NET-TCP-001' -Severity 'LOW' `
            -Title 'TCP Receive Window Auto-Tuning ist deaktiviert' `
            -Recommendation 'Auto-Tuning aktivieren (netsh int tcp set global autotuninglevel=normal) - bessere Durchsatzwerte.' `
            -FixCommands @('netsh.exe int tcp set global autotuninglevel=normal') | Out-Null
    } else {
        Add-Finding -Category 'Network' -Id 'NET-TCP-001' -Severity 'OK' -Title 'TCP-Grundeinstellungen OK' -Evidence (Trunc $r.Output 300) | Out-Null
    }

    # TCP-Portauslastung / Verbindungen
    try {
        $est = @(Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue)
        Add-Finding -Category 'Network' -Id 'NET-TCP-002' -Severity 'INFO' `
            -Title ("Etablierte TCP-Verbindungen: {0}" -f $est.Count) | Out-Null
    } catch { }
}

function Test-Connectivity {
    # Grundlegende Erreichbarkeit (nur INFO, keine harte Bewertung)
    $results = @()
    foreach ($target in @('1.1.1.1', '8.8.8.8')) {
        $r = Invoke-Native -FilePath 'ping.exe' -Arguments @('-n','2','-w','2000', $target) -TimeoutSec 15
        $ok = ($r.Output -match 'TTL=')
        $results += ("{0}: {1}" -f $target, $(if ($ok) { 'erreichbar' } else { 'NICHT erreichbar' }))
    }
    Save-Raw -Name 'Connectivity_Ping' -Content ($results -join "`r`n") -SubDir 'Commands' | Out-Null

    $dnsExt = $null
    try { $dnsExt = Resolve-DnsName -Name 'www.microsoft.com' -QuickTimeout -ErrorAction Stop } catch { }

    if ($results -match 'NICHT erreichbar' -and -not $dnsExt) {
        Add-Finding -Category 'Network' -Id 'NET-CON-001' -Severity 'MEDIUM' `
            -Title 'Keine externe Erreichbarkeit (Ping/DNS nach aussen schlaegt fehl)' `
            -Evidence ($results -join ' | ') `
            -Recommendation 'Fuer Internet-Updates/Lizenzen noetig: Gateway, DNS-Forwarder, Firewall/Proxy pruefen. Auf air-gapped Systemen ignorieren.' | Out-Null
    } else {
        Add-Finding -Category 'Network' -Id 'NET-CON-001' -Severity 'OK' `
            -Title 'Externe Erreichbarkeit OK' `
            -Evidence ($results -join ' | ') | Out-Null
    }
}

function Invoke-NetworkChecks {
    Invoke-Check -Category 'Network' -Name 'Netzwerkkonfiguration & DNS' -Script { Test-NetworkConfig }
    Invoke-Check -Category 'Network' -Name 'Windows-Firewall' -Script { Test-Firewall }
    Invoke-Check -Category 'Network' -Name 'SMB-Einstellungen' -Script { Test-SmbSettings }
    Invoke-Check -Category 'Network' -Name 'Lauschende Ports' -Script { Test-ListeningPorts }
    Invoke-Check -Category 'Network' -Name 'Proxy-Einstellungen' -Script { Test-ProxySettings }
    Invoke-Check -Category 'Network' -Name 'TCP-Einstellungen' -Script { Test-TcpSettings }
    Invoke-Check -Category 'Network' -Name 'Erreichbarkeit' -Script { Test-Connectivity }
}
