# ============================================================================
#  LuxLens - Checks.RdpRds.ps1
#  RDP-Einstellungen, RDS-Rollen, Lizenzierung, Sitzungen, Zertifikate
# ============================================================================

function Test-RdpBasics {
    $tsKey   = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server'
    $rdpKey  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'

    $deny = Get-RegValue $tsKey 'fDenyTSConnections' 1
    if ($deny -eq 1) {
        Add-Finding -Category 'RDP' -Id 'RDP-001' -Severity 'MEDIUM' `
            -Title 'Remotedesktop ist DEAKTIVIERT (fDenyTSConnections = 1)' `
            -Recommendation 'Fernwartung nur bei Bedarf aktivieren und NLA erzwingen.' `
            -FixCommands @("Set-ItemProperty -Path '$tsKey' -Name fDenyTSConnections -Value 0", 'Enable-NetFirewallRule -DisplayGroup "Remotedesktop"') | Out-Null
    } else {
        Add-Finding -Category 'RDP' -Id 'RDP-001' -Severity 'OK' -Title 'Remotedesktop ist aktiviert' | Out-Null
    }

    $port = Get-RegValue $rdpKey 'PortNumber' 3389
    if ($port -ne 3389) {
        Add-Finding -Category 'RDP' -Id 'RDP-002' -Severity 'INFO' `
            -Title ("RDP-Port ist geaendert: {0}" -f $port) `
            -Recommendation 'Firewall-Regeln und Verbindungsdaten entsprechend anpassen.' | Out-Null
    } else {
        Add-Finding -Category 'RDP' -Id 'RDP-002' -Severity 'INFO' -Title "RDP-Port: $port (Standard)" | Out-Null
    }

    # NLA
    $nla = Get-RegValue $rdpKey 'UserAuthentication' 0
    if ($nla -ne 1) {
        Add-Finding -Category 'RDP' -Id 'RDP-003' -Severity 'HIGH' `
            -Title 'Network Level Authentication (NLA) ist NICHT erzwungen' `
            -Detail ("UserAuthentication = {0}" -f $nla) `
            -Recommendation 'NLA aktivieren - schuetzt vor RDP-Schwachstellen (BlueKeep etc.) und reduziert Last.' `
            -FixCommands @("Set-ItemProperty -Path '$rdpKey' -Name UserAuthentication -Value 1") | Out-Null
    } else {
        Add-Finding -Category 'RDP' -Id 'RDP-003' -Severity 'OK' -Title 'NLA ist erzwungen (UserAuthentication = 1)' | Out-Null
    }

    # Sicherheitsebene
    $secLayer = Get-RegValue $rdpKey 'SecurityLayer' 1
    $secNames = @{ '0' = 'RDP-Sicherheitsebene (verschluesselt, kein TLS)'; '1' = 'Negotiate (TLS bevorzugt)'; '2' = 'TLS erzwungen' }
    if ($secLayer -eq 0) {
        Add-Finding -Category 'RDP' -Id 'RDP-004' -Severity 'MEDIUM' `
            -Title "RDP-Sicherheitsebene: $($secNames['0'])" `
            -Recommendation 'SecurityLayer auf 2 (TLS) setzen.' `
            -FixCommands @("Set-ItemProperty -Path '$rdpKey' -Name SecurityLayer -Value 2") | Out-Null
    } else {
        Add-Finding -Category 'RDP' -Id 'RDP-004' -Severity 'OK' `
            -Title ("RDP-Sicherheitsebene: {0}" -f $secNames[[string]$secLayer]) | Out-Null
    }

    # Verschluesselungsstufe
    $minEnc = Get-RegValue $rdpKey 'MinEncryptionLevel' 1
    $encNames = @{ '1' = 'Niedrig (nur Client->Server)'; '2' = 'Clientkompatibel (Standard)'; '3' = 'Hoch (128-Bit)'; '4' = 'FIPS-kompatibel' }
    if ($minEnc -le 1) {
        Add-Finding -Category 'RDP' -Id 'RDP-005' -Severity 'MEDIUM' `
            -Title "RDP-Verschluesselung: $($encNames[[string]$minEnc])" `
            -Recommendation 'MinEncryptionLevel auf 2 oder 3 setzen.' `
            -FixCommands @("Set-ItemProperty -Path '$rdpKey' -Name MinEncryptionLevel -Value 3") | Out-Null
    } else {
        Add-Finding -Category 'RDP' -Id 'RDP-005' -Severity 'OK' `
            -Title ("RDP-Verschluesselung: {0}" -f $encNames[[string]$minEnc]) | Out-Null
    }

    # Zeitlimits fuer Sitzungen
    $maxDisc = Get-RegValue $rdpKey 'MaxDisconnectionTime' 0
    $maxIdle = Get-RegValue $rdpKey 'MaxIdleTime' 0
    if ($maxDisc -eq 0) {
        Add-Finding -Category 'RDP' -Id 'RDP-006' -Severity 'LOW' `
            -Title 'Trennungszeitlimit fuer RDP-Sitzungen nicht gesetzt' `
            -Detail ("MaxDisconnectionTime = 0 (unbegrenzt), MaxIdleTime = {0}" -f $maxIdle) `
            -Recommendation 'Getrennte Sitzungen zeitlich begrenzen (z.B. 8 h = 28800000 ms), damit Ressourcen freigegeben werden.' `
            -FixCommands @("Set-ItemProperty -Path '$rdpKey' -Name MaxDisconnectionTime -Value 28800000") | Out-Null
    } else {
        Add-Finding -Category 'RDP' -Id 'RDP-006' -Severity 'OK' `
            -Title ("RDP-Zeitlimits: Trennung {0} min, Leerlauf {1} min" -f ($maxDisc / 60000), ($maxIdle / 60000)) | Out-Null
    }

    # Keep-Alive
    $ka = Get-RegValue $rdpKey 'KeepAliveEnable' 0
    if ($ka -ne 1) {
        Add-Finding -Category 'RDP' -Id 'RDP-007' -Severity 'LOW' `
            -Title 'RDP Keep-Alive ist nicht aktiviert' `
            -Recommendation 'KeepAliveEnable=1 verhindert, dass inaktive Sitzungen unbeabsichtigt getrennt werden.' `
            -FixCommands @("Set-ItemProperty -Path '$rdpKey' -Name KeepAliveEnable -Value 1") | Out-Null
    }
}

function Test-RdpCertificate {
    try {
        $ts = Get-CimInstance -Namespace 'root\CIMV2\TerminalServices' -ClassName 'Win32_TSGeneralSetting' -Filter "TerminalName='RDP-Tcp'" -ErrorAction Stop
        $hash = $ts.SSLCertificateSHA1Hash
        if (-not $hash -or $hash -eq '0000000000000000000000000000000000000000') {
            Add-Finding -Category 'RDP' -Id 'RDP-CERT-001' -Severity 'MEDIUM' `
                -Title 'RDP-Listener hat kein eigenes Zertifikat (Selbstsigniert/Standard)' `
                -Recommendation 'Eigenes Zertifikat (Domänen-PKI oder aehnliches) fuer den RDP-Listener hinterlegen.' | Out-Null
            return
        }
        $cert = Get-ChildItem Cert:\LocalMachine\My, Cert:\LocalMachine\'Remote Desktop' -ErrorAction SilentlyContinue |
            Where-Object { $_.Thumbprint -eq $hash } | Select-Object -First 1
        if ($cert) {
            $days = [int]((New-TimeSpan -Start (Get-Date) -End $cert.NotAfter).TotalDays)
            if ($days -lt 0) {
                Add-Finding -Category 'RDP' -Id 'RDP-CERT-001' -Severity 'HIGH' `
                    -Title 'RDP-Zertifikat ist ABGELAUFEN' `
                    -Evidence ("Subject: {0} | Abgelaufen am: {1}" -f $cert.Subject, $cert.NotAfter.ToString('yyyy-MM-dd')) `
                    -Recommendation 'Zertifikat erneuern und dem RDP-Listener zuweisen.' | Out-Null
            } elseif ($days -lt 30) {
                Add-Finding -Category 'RDP' -Id 'RDP-CERT-001' -Severity 'MEDIUM' `
                    -Title ("RDP-Zertifikat laeuft in {0} Tagen ab" -f $days) `
                    -Evidence ("Subject: {0} | Gueltig bis: {1}" -f $cert.Subject, $cert.NotAfter.ToString('yyyy-MM-dd')) `
                    -Recommendation 'Zertifikat rechtzeitig erneuern.' | Out-Null
            } else {
                Add-Finding -Category 'RDP' -Id 'RDP-CERT-001' -Severity 'OK' `
                    -Title ("RDP-Zertifikat gueltig (noch {0} Tage)" -f $days) `
                    -Evidence ("Subject: {0} | Thumbprint: {1}" -f $cert.Subject, $cert.Thumbprint) | Out-Null
            }
        } else {
            Add-Finding -Category 'RDP' -Id 'RDP-CERT-001' -Severity 'LOW' `
                -Title 'RDP-Zertifikat im Zertifikatspeicher nicht gefunden' `
                -Evidence ("Thumbprint: {0}" -f $hash) `
                -Recommendation 'Zertifikat pruefen (evtl. entfernt/geloescht) und neu zuweisen.' | Out-Null
        }
    } catch {
        Add-Finding -Category 'RDP' -Id 'RDP-CERT-001' -Severity 'SKIPPED' `
            -Title 'RDP-Listener-Zertifikat nicht abfragbar' -Detail $_.Exception.Message | Out-Null
    }
}

function Test-RdpFirewall {
    $rules = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Remote Desktop|Remotedesktop|RDP' -and $_.Direction -eq 'Inbound' })
    if ($rules.Count -eq 0) {
        Add-Finding -Category 'RDP' -Id 'RDP-FW-001' -Severity 'INFO' `
            -Title 'Keine RDP-Firewallregeln gefunden (RDP evtl. deaktiviert oder Regeln umbenannt)' | Out-Null
        return
    }
    $enabled = @($rules | Where-Object { $_.Enabled -eq 'True' })
    if ($enabled.Count -eq 0) {
        Add-Finding -Category 'RDP' -Id 'RDP-FW-001' -Severity 'MEDIUM' `
            -Title 'RDP-Firewallregeln vorhanden, aber alle deaktiviert' `
            -Recommendation 'RDP-Regeln aktivieren oder RDP-Zugriff bewusst unterbinden.' | Out-Null
    } else {
        $detail = ($enabled | ForEach-Object { "{0} [{1}]" -f $_.DisplayName, $_.Profile }) -join '; '
        Add-Finding -Category 'RDP' -Id 'RDP-FW-001' -Severity 'OK' `
            -Title ("RDP-Firewallregeln aktiv: {0}" -f $enabled.Count) `
            -Evidence (Trunc $detail 500) | Out-Null
    }

    # RDP-Port erreichbar?
    $port = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' 'PortNumber' 3389
    $listener = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
    if ($listener) {
        Add-Finding -Category 'RDP' -Id 'RDP-FW-002' -Severity 'OK' `
            -Title ("RDP-Listener lauscht auf Port {0}" -f $port) | Out-Null
    } else {
        Add-Finding -Category 'RDP' -Id 'RDP-FW-002' -Severity 'HIGH' `
            -Title ("Kein RDP-Listener auf Port {0}" -f $port) `
            -Recommendation 'TermService-Dienst und RDP-Tcp-Listener pruefen (qwinsta, Ereignisprotokoll TerminalServices).' | Out-Null
    }
}

function Test-RdpSessions {
    $r = Invoke-Native -FilePath 'qwinsta.exe' -Arguments @() -TimeoutSec 30
    Save-Raw -Name 'RDP_Sessions_qwinsta' -Content $r.Output -SubDir 'Commands' | Out-Null

    if ($r.ExitCode -ne 0 -and -not $r.Output) {
        Add-Finding -Category 'RDP' -Id 'RDP-SESS-000' -Severity 'SKIPPED' -Title 'Sitzungen konnten nicht abgefragt werden (qwinsta)' | Out-Null
        return
    }
    $lines = @($r.Output -split "`r?`n" | Where-Object { $_ -match '\S' })
    $sessions = @()
    foreach ($l in $lines) {
        if ($l -match '^\s*(\S+)\s+(\S+)?\s+(\d+)\s+(\S+)') {
            $sessions += [pscustomobject]@{ SessName = $Matches[1]; User = $Matches[2]; Id = $Matches[3]; State = $Matches[4] }
        }
    }
    $active = @($sessions | Where-Object { $_.State -eq 'Active' })
    $disc = @($sessions | Where-Object { $_.State -eq 'Disc' -or $_.State -match 'Getrennt' })

    if ($disc.Count -gt 5) {
        Add-Finding -Category 'RDP' -Id 'RDP-SESS-001' -Severity 'MEDIUM' `
            -Title ("Viele getrennte RDP-Sitzungen: {0}" -f $disc.Count) `
            -Evidence (Trunc ($r.Output) 500) `
            -Recommendation 'Getrennte Sitzungen abmelden (logoff <ID>) und Zeitlimits konfigurieren - jede Sitzung belegt RAM/CPU.' | Out-Null
    } else {
        Add-Finding -Category 'RDP' -Id 'RDP-SESS-001' -Severity 'OK' `
            -Title ("RDP-Sitzungen: {0} aktiv, {1} getrennt" -f $active.Count, $disc.Count) `
            -Evidence (Trunc $r.Output 500) | Out-Null
    }
}

function Test-RdsRoles {
    $rdsRoles = @()
    if (Get-CommandSafe 'Get-WindowsFeature') {
        try {
            $rdsRoles = @(Get-WindowsFeature -ErrorAction Stop | Where-Object { $_.Name -like 'RDS*' -and $_.InstallState -eq 'Installed' })
        } catch { }
    }
    if ($rdsRoles.Count -eq 0) {
        Add-Finding -Category 'RDS' -Id 'RDS-ROLE-000' -Severity 'SKIPPED' `
            -Title 'Keine RDS-Rollen installiert (nur einfacher RDP-Zugriff)' | Out-Null
        return
    }

    $names = ($rdsRoles | ForEach-Object { $_.Name }) -join ', '
    Add-Finding -Category 'RDS' -Id 'RDS-ROLE-001' -Severity 'INFO' `
        -Title ("RDS-Rollen installiert: {0}" -f ($rdsRoles.Count)) `
        -Evidence $names | Out-Null

    # Lizenzierung
    $licRole = $rdsRoles | Where-Object { $_.Name -eq 'RDS-Licensing' }
    if ($licRole) {
        Add-Finding -Category 'RDS' -Id 'RDS-LIC-001' -Severity 'INFO' `
            -Title 'RDS-Lizenzserver installiert' `
            -Recommendation 'Verfuegbare Lizenzen (CALs) und Ausstellungsmodus (Pro Benutzer/Pro Geraet) pruefen.' | Out-Null
    } elseif ($rdsRoles | Where-Object { $_.Name -eq 'RDS-RD-Server' }) {
        Add-Finding -Category 'RDS' -Id 'RDS-LIC-001' -Severity 'MEDIUM' `
            -Title 'RDS-Sitzungshost OHNE Lizenzserver konfiguriert' `
            -Recommendation 'RDS-Lizenzserver installieren/zuweisen. Ohne Lizenzen laeuft die Grace-Periode (120 Tage) ab, danach keine Anmeldung mehr.' | Out-Null
    }

    # Grace-Period
    $grace = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\RCM\GracePeriod' 'TimeLeft' $null
    if ($grace) {
        $mins = [int64]$grace / 600000000.0
        $daysLeft = [math]::Round($mins / 1440, 1)
        if ($daysLeft -lt 14) {
            Add-Finding -Category 'RDS' -Id 'RDS-LIC-002' -Severity 'HIGH' `
                -Title ("RDS-Grace-Period laeuft in {0} Tagen ab" -f $daysLeft) `
                -Recommendation 'RDS-CALs zuweisen/lizenzieren, sonst koennen sich Benutzer nicht mehr anmelden.' | Out-Null
        } else {
            Add-Finding -Category 'RDS' -Id 'RDS-LIC-002' -Severity 'INFO' `
                -Title ("RDS-Grace-Period: noch {0} Tage" -f $daysLeft) | Out-Null
        }
    }

    # RD Gateway / Broker
    if ($rdsRoles | Where-Object { $_.Name -eq 'RDS-Gateway' }) {
        Add-Finding -Category 'RDS' -Id 'RDS-GW-001' -Severity 'INFO' `
            -Title 'RD Gateway installiert' `
            -Recommendation 'Gateway-Zertifikat, CAP/RAP-Richtlinien und Ereignisprotokoll (TerminalServices-Gateway) pruefen.' | Out-Null
        try {
            $gwEvents = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-TerminalServices-Gateway/Operational'; Level = 1, 2; StartTime = (Get-Date).AddDays(-1 * $script:CtxEventDays) } -MaxEvents 100 -ErrorAction Stop)
            if ($gwEvents.Count -gt 0) {
                Add-Finding -Category 'RDS' -Id 'RDS-GW-002' -Severity 'MEDIUM' `
                    -Title ("RD Gateway: {0} Fehler/Warnungen" -f $gwEvents.Count) `
                    -Detail (Trunc (($gwEvents | Select-Object -First 5 | ForEach-Object { "ID {0}: {1}" -f $_.Id, (Trunc $_.Message 200) }) -join ' | ') 800) | Out-Null
            }
        } catch { }
    }

    if ($rdsRoles | Where-Object { $_.Name -eq 'RDS-Connection-Broker' }) {
        Add-Finding -Category 'RDS' -Id 'RDS-BRK-001' -Severity 'INFO' `
            -Title 'RD-Verbindungsbroker installiert (Sammlungen moeglich)' `
            -Recommendation 'Sammlungen/Hosts pruefen, falls RDS-Sammlungen genutzt werden: Get-RDSessionCollection (RDS-Modul).' | Out-Null
    }
}

function Test-RdpEventLogs {
    $logs = @(
        @{ Log = 'Microsoft-Windows-TerminalServices-LocalSessionManager/Operational'; Name = 'Lokale Sitzungsverwaltung' },
        @{ Log = 'Microsoft-Windows-TerminalServices-RemoteConnectionManager/Operational'; Name = 'Remoteverbindungs-Manager' },
        @{ Log = 'Microsoft-Windows-TerminalServices-Licensing/Operational'; Name = 'RDS-Lizenzierung' }
    )
    foreach ($l in $logs) {
        $evts = $null
        try {
            $evts = @(Get-WinEvent -FilterHashtable @{ LogName = $l.Log; Level = 1, 2; StartTime = (Get-Date).AddDays(-1 * $script:CtxEventDays) } -MaxEvents 300 -ErrorAction Stop)
        } catch { continue }

        if ($evts.Count -gt 0) {
            $groups = $evts | Group-Object Id | Sort-Object Count -Descending | Select-Object -First 6
            $detail = ($groups | ForEach-Object { "ID {0}: {1}x - {2}" -f $_.Name, $_.Count, (Trunc ($_.Group | Select-Object -First 1).Message 250) }) -join "`n"
            Save-Raw -Name ("RDP_Log_{0}" -f ($l.Name -replace '\s','_')) -Content $detail -SubDir 'EventLogs' | Out-Null

            $sev = 'MEDIUM'
            if ($l.Log -match 'Licensing') { $sev = 'HIGH' }
            Add-Finding -Category 'RDP' -Id ("RDP-EVT-{0}" -f ($l.Log -replace '\W','')) -Severity $sev `
                -Title ("{0}: {1} Fehler/Warnungen" -f $l.Name, $evts.Count) `
                -Detail (Trunc $detail 800) `
                -Recommendation 'Ereignisse im Detail pruefen (Lizenzfehler 4105/1130, Sitzungsfehler 21/23/24/25).' | Out-Null
        }
    }

    # Erfolgreiche Anmeldungen (1149)
    try {
        $auth = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-TerminalServices-RemoteConnectionManager/Operational'; Id = 1149; StartTime = (Get-Date).AddDays(-1 * $script:CtxEventDays) } -MaxEvents 500 -ErrorAction Stop)
        Add-Finding -Category 'RDP' -Id 'RDP-EVT-1149' -Severity 'INFO' `
            -Title ("RDP-Anmeldeversuche (ID 1149): {0} in den letzten {1} Tagen" -f $auth.Count, $script:CtxEventDays) | Out-Null
    } catch { }
}

function Test-RdpUserRights {
    # Wer darf per RDP anmelden?
    try {
        $tmp = Join-Path $env:TEMP ("wan_sec_" + [guid]::NewGuid().ToString('N') + '.cfg')
        $r = Invoke-Native -FilePath 'secedit.exe' -Arguments @('/export','/cfg', "`"$tmp`"", '/quiet') -TimeoutSec 60
        if (Test-Path $tmp) {
            $content = Get-Content -LiteralPath $tmp -Raw -ErrorAction SilentlyContinue
            if ($content -match '(?m)^SeRemoteInteractiveLogonRight\s*=\s*(.+)$') {
                $sids = $Matches[1].Trim()
                Save-Raw -Name 'RDP_LogonRight' -Content ("SeRemoteInteractiveLogonRight = $sids") -SubDir 'Commands' | Out-Null
                Add-Finding -Category 'RDP' -Id 'RDP-RIGHT-001' -Severity 'INFO' `
                    -Title 'RDP-Anmelderechte (SeRemoteInteractiveLogonRight) erfasst' `
                    -Evidence ("SIDs: {0}" -f (Trunc $sids 400)) `
                    -Recommendation 'Pruefen, dass nur Administratoren/Remote Desktop Users das Recht haben.' | Out-Null
            }
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    } catch {
        Add-Finding -Category 'RDP' -Id 'RDP-RIGHT-001' -Severity 'SKIPPED' -Title 'RDP-Anmelderechte nicht auswertbar' -Detail $_.Exception.Message | Out-Null
    }
}

function Invoke-RdpChecks {
    Invoke-Check -Category 'RDP' -Name 'RDP-Grundeinstellungen' -Script { Test-RdpBasics }
    Invoke-Check -Category 'RDP' -Name 'RDP-Zertifikat' -Script { Test-RdpCertificate }
    Invoke-Check -Category 'RDP' -Name 'RDP-Firewall & Listener' -Script { Test-RdpFirewall }
    Invoke-Check -Category 'RDP' -Name 'RDP-Sitzungen' -Script { Test-RdpSessions }
    Invoke-Check -Category 'RDS' -Name 'RDS-Rollen & Lizenzierung' -Script { Test-RdsRoles }
    Invoke-Check -Category 'RDP' -Name 'RDP-Ereignisprotokolle' -Script { Test-RdpEventLogs }
    Invoke-Check -Category 'RDP' -Name 'RDP-Anmelderechte' -Script { Test-RdpUserRights }
}
