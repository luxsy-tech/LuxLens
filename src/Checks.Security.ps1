# ============================================================================
#  LuxLens - Checks.Security.ps1
#  Defender, UAC, lokale Administratoren, LSASS, Audit, Zertifikate
# ============================================================================

function Test-Defender {
    if (-not (Get-CommandSafe 'Get-MpComputerStatus')) {
        Add-Finding -Category 'Security' -Id 'SEC-DEF-000' -Severity 'SKIPPED' `
            -Title 'Windows Defender Cmdlets nicht verfuegbar (andere AV-Loesung?)' `
            -Recommendation 'Installierte Virenschutzloesung pruefen und dokumentieren.' | Out-Null
        return
    }
    $mp = $null
    try {
        $mp = Get-MpComputerStatus -ErrorAction Stop
    } catch {
        $windefend = Get-Service -Name 'WinDefend' -ErrorAction SilentlyContinue
        $state = if ($windefend) { "WinDefend-Dienst: $($windefend.Status)" } else { 'WinDefend-Dienst nicht vorhanden' }
        Add-Finding -Category 'Security' -Id 'SEC-DEF-000' -Severity 'MEDIUM' `
            -Title 'Windows Defender Status nicht abfragbar' `
            -Detail ("{0} | Fehler: {1}" -f $state, $_.Exception.Message) `
            -Recommendation 'Pruefen, ob eine Drittanbieter-Virenschutzloesung installiert ist (ggf. deaktivierter/entfernter Defender) und dokumentieren.' | Out-Null
        return
    }
    try {
        $sigAge = $mp.AntivirusSignatureAge
        if (-not $mp.RealTimeProtectionEnabled) {
            Add-Finding -Category 'Security' -Id 'SEC-DEF-001' -Severity 'HIGH' `
                -Title 'Windows Defender Echtzeitschutz ist DEAKTIVIERT' `
                -Detail ("AMServiceEnabled: {0} | AntivirusEnabled: {1}" -f $mp.AMServiceEnabled, $mp.AntivirusEnabled) `
                -Recommendation 'Echtzeitschutz aktivieren oder nachweisen, dass eine andere AV-Loesung aktiv ist.' `
                -FixCommands @('Set-MpPreference -DisableRealtimeMonitoring $false') | Out-Null
        } else {
            Add-Finding -Category 'Security' -Id 'SEC-DEF-001' -Severity 'OK' `
                -Title 'Windows Defender Echtzeitschutz aktiv' | Out-Null
        }

        if ($sigAge -gt 7) {
            Add-Finding -Category 'Security' -Id 'SEC-DEF-002' -Severity 'MEDIUM' `
                -Title ("Defender-Signaturen {0} Tage alt" -f $sigAge) `
                -Detail ("SignatureVersion: {0}" -f $mp.AntivirusSignatureVersion) `
                -Recommendation 'Signaturen aktualisieren (Update-MpSignature), Update-Erreichbarkeit/WSUS pruefen.' `
                -FixCommands @('Update-MpSignature') | Out-Null
        } else {
            Add-Finding -Category 'Security' -Id 'SEC-DEF-002' -Severity 'OK' `
                -Title ("Defender-Signaturen aktuell ({0} Tage alt)" -f $sigAge) | Out-Null
        }

        if ($mp.QuickScanAge -gt 30 -or $mp.FullScanAge -gt 60) {
            Add-Finding -Category 'Security' -Id 'SEC-DEF-003' -Severity 'LOW' `
                -Title ("Defender-Scans veraltet (Quick: {0} Tage, Full: {1} Tage)" -f $mp.QuickScanAge, $mp.FullScanAge) `
                -Recommendation 'Regelmaessige Scans ueber geplante Aufgaben einrichten.' | Out-Null
        }
    } catch {
        Add-Finding -Category 'Security' -Id 'SEC-DEF-000' -Severity 'SKIPPED' -Title 'Defender-Status nicht abfragbar' -Detail $_.Exception.Message | Out-Null
    }

    # Andere AV-Produkte?
    try {
        $av = @(Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName 'AntiVirusProduct' -ErrorAction Stop)
        if ($av.Count -gt 0) {
            Add-Finding -Category 'Security' -Id 'SEC-AV-001' -Severity 'INFO' `
                -Title ("Installierte AV-Produkte: {0}" -f (($av | ForEach-Object { $_.displayName }) -join ', ')) | Out-Null
        }
    } catch { }
}

function Test-Uac {
    $enableLua = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA' 1
    $consent = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'ConsentPromptBehaviorAdmin' 5
    if ($enableLua -ne 1) {
        Add-Finding -Category 'Security' -Id 'SEC-UAC-001' -Severity 'HIGH' `
            -Title 'Benutzerkontensteuerung (UAC) ist DEAKTIVIERT' `
            -Detail ("EnableLUA = {0}" -f $enableLUA) `
            -Recommendation 'UAC aktivieren - ohne UAC arbeiten alle Prozesse mit erhoehten Rechten (massives Risiko).' `
            -FixCommands @("Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name EnableLUA -Value 1") | Out-Null
    } elseif ($consent -eq 0) {
        Add-Finding -Category 'Security' -Id 'SEC-UAC-001' -Severity 'MEDIUM' `
            -Title 'UAC: keine Aufforderung fuer Administratoren (ConsentPromptBehaviorAdmin = 0)' `
            -Recommendation 'Aufforderung aktivieren (Wert 2 = "Sicherheitsabfrage").' | Out-Null
    } else {
        Add-Finding -Category 'Security' -Id 'SEC-UAC-001' -Severity 'OK' `
            -Title ("UAC aktiv (EnableLUA={0}, ConsentPrompt={1})" -f $enableLUA, $consent) | Out-Null
    }
}

function Test-LocalAdmins {
    if ($script:Ctx.IsDomainController) {
        Add-Finding -Category 'Security' -Id 'SEC-ADM-000' -Severity 'SKIPPED' `
            -Title 'Lokale Gruppen auf DC nicht relevant - Domänen-Admins pruefen (Domain Admins)' | Out-Null
        return
    }
    try {
        $admins = @(Get-LocalGroupMember -Group 'Administratoren' -ErrorAction Stop)
    } catch {
        try { $admins = @(Get-LocalGroupMember -Group 'Administrators' -ErrorAction Stop) } catch {
            Add-Finding -Category 'Security' -Id 'SEC-ADM-000' -Severity 'SKIPPED' -Title 'Lokale Administratoren nicht abfragbar' -Detail $_.Exception.Message | Out-Null
            return
        }
    }
    $names = ($admins | ForEach-Object { $_.Name }) -join ', '
    Save-Raw -Name 'LocalAdmins' -Content $names -SubDir 'Commands' | Out-Null

    $risky = @($admins | Where-Object { $_.Name -match 'Domain Users|Jeder|Everyone|Authenticated Users|Domänen-Benutzer' })
    if ($risky.Count -gt 0) {
        Add-Finding -Category 'Security' -Id 'SEC-ADM-001' -Severity 'CRITICAL' `
            -Title "Breite Gruppen in lokalen Administratoren: $(($risky | ForEach-Object { $_.Name }) -join ', ')" `
            -Evidence $names `
            -Recommendation 'Diese Gruppen SOFORT aus "Administratoren" entfernen - jeder Domänenbenutzer haette Adminrechte.' `
            -FixCommands @('Get-LocalGroupMember -Group Administrators', 'Remove-LocalGroupMember -Group Administrators -Member "<Gruppe>"') | Out-Null
    } elseif ($admins.Count -gt 8) {
        Add-Finding -Category 'Security' -Id 'SEC-ADM-001' -Severity 'MEDIUM' `
            -Title ("Viele lokale Administratoren: {0}" -f $admins.Count) `
            -Evidence (Trunc $names 600) `
            -Recommendation 'Administratoren-Gruppe verschlanken (Least-Privilege), LAPS fuer lokale Passwoerter einsetzen.' | Out-Null
    } else {
        Add-Finding -Category 'Security' -Id 'SEC-ADM-001' -Severity 'OK' `
            -Title ("Lokale Administratoren: {0} ({1})" -f $admins.Count, (Trunc $names 300)) | Out-Null
    }
}

function Test-GuestAndUsers {
    try {
        $allUsers = @(Get-LocalUser -ErrorAction Stop)
    } catch {
        Add-Finding -Category 'Security' -Id 'SEC-GUEST' -Severity 'SKIPPED' -Title 'Lokale Konten nicht abfragbar' -Detail $_.Exception.Message | Out-Null
        return
    }

    # Gastkonto ueber SID erkennen (-501), da sprachabhaengiger Name
    $guest = @($allUsers | Where-Object { $_.SID.Value -match '-501$' }) | Select-Object -First 1
    if ($guest -and $guest.Enabled) {
        Add-Finding -Category 'Security' -Id 'SEC-GUEST' -Severity 'HIGH' `
            -Title ("Gastkonto ({0}) ist AKTIVIERT" -f $guest.Name) `
            -Recommendation 'Gastkonto deaktivieren.' `
            -FixCommands @(("Disable-LocalUser -Name '{0}'" -f $guest.Name)) | Out-Null
    } elseif ($guest) {
        Add-Finding -Category 'Security' -Id 'SEC-GUEST' -Severity 'OK' `
            -Title ("Gastkonto ({0}) deaktiviert" -f $guest.Name) | Out-Null
    } else {
        Add-Finding -Category 'Security' -Id 'SEC-GUEST' -Severity 'OK' `
            -Title 'Kein Gastkonto vorhanden' | Out-Null
    }

    $neverExpire = @($allUsers | Where-Object { $_.PasswordNeverExpires -and $_.Enabled })
    if ($neverExpire.Count -gt 0) {
        Add-Finding -Category 'Security' -Id 'SEC-USER-PW' -Severity 'LOW' `
            -Title ("Lokale Benutzer mit nie ablaufendem Passwort: {0}" -f (($neverExpire | ForEach-Object { $_.Name }) -join ', ')) `
            -Recommendation 'Passwortablauf erzwingen oder Dienstkonten dokumentieren.' | Out-Null
    }
}

function Test-LSassAndCredentialProtection {
    $runAsPpl = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' 'RunAsPPL' 0
    if ($runAsPpl -lt 1) {
        Add-Finding -Category 'Security' -Id 'SEC-LSASS-001' -Severity 'MEDIUM' `
            -Title 'LSASS-Schutz (RunAsPPL) nicht aktiv' `
            -Detail ("RunAsPPL = {0}" -f $runAsPpl) `
            -Recommendation 'LSASS als geschuetzter Prozess ausfuehren (RunAsPPL=1) - erschwert Credential-Dumping. Voraussetzung: kompatible AV/Smartcard-Treiber.' `
            -FixCommands @("Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name RunAsPPL -Value 1 -Type DWord") | Out-Null
    } else {
        Add-Finding -Category 'Security' -Id 'SEC-LSASS-001' -Severity 'OK' `
            -Title ("LSASS-Schutz aktiv (RunAsPPL={0})" -f $runAsPpl) | Out-Null
    }

    $wdigest = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' 'UseLogonCredential' 0
    if ($wdigest -eq 1) {
        Add-Finding -Category 'Security' -Id 'SEC-WDIGEST' -Severity 'CRITICAL' `
            -Title 'WDigest speichert Klartext-Passwoerter im Speicher (UseLogonCredential = 1)' `
            -Recommendation 'SOFORT auf 0 setzen - sonst koennen Passwoerter aus dem RAM ausgelesen werden.' `
            -FixCommands @("Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SecurityProviders\WDigest' -Name UseLogonCredential -Value 0") | Out-Null
    } else {
        Add-Finding -Category 'Security' -Id 'SEC-WDIGEST' -Severity 'OK' `
            -Title 'WDigest-Klartextpasswoerter deaktiviert' | Out-Null
    }

    $llmnr = Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' 'EnableMulticast' $null
    if ($null -eq $llmnr -or $llmnr -eq 1) {
        Add-Finding -Category 'Security' -Id 'SEC-LLMNR' -Severity 'LOW' `
            -Title 'LLMNR/NetBIOS-Multicast aktiv (Standard)' `
            -Recommendation 'LLMNR deaktivieren (EnableMulticast=0) - Angriffsvektor fuer Spoofing/Relay.' `
            -FixCommands @("New-ItemProperty -Path 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient' -Name EnableMulticast -Value 0 -PropertyType DWord -Force") | Out-Null
    } else {
        Add-Finding -Category 'Security' -Id 'SEC-LLMNR' -Severity 'OK' -Title 'LLMNR deaktiviert' | Out-Null
    }

    # Credential Guard
    try {
        $dg = Get-CimInstance -ClassName 'Win32_DeviceGuard' -Namespace 'root\Microsoft\Windows\DeviceGuard' -ErrorAction Stop
        $vbs = ($dg.VirtualizationBasedSecurityStatus -eq 2)
        Add-Finding -Category 'Security' -Id 'SEC-CG-001' -Severity 'INFO' `
            -Title ("Credential/Virtualization-Based Security Status: {0}" -f $dg.VirtualizationBasedSecurityStatus) `
            -Recommendation 'Fuer hohe Sicherheitsanforderungen Credential Guard aktivieren (Voraussetzung: VBS/Hyper-V-faehig).' | Out-Null
    } catch { }
}

function Test-AuditPolicy {
    $r = Invoke-Native -FilePath 'auditpol.exe' -Arguments @('/get','/category:*') -TimeoutSec 60
    Save-Raw -Name 'AuditPolicy' -Content $r.Output -SubDir 'Commands' | Out-Null
    if ($r.ExitCode -ne 0) {
        Add-Finding -Category 'Security' -Id 'SEC-AUDIT-000' -Severity 'SKIPPED' -Title 'Auditpolicy nicht abfragbar' | Out-Null
        return
    }
    $lines = $r.Output -split "`r?`n"
    $noAudit = @($lines | Where-Object { $_ -match 'No Auditing|Keine Überwachung|Keine Ueberwachung' })
    if ($noAudit.Count -gt 15) {
        Add-Finding -Category 'Security' -Id 'SEC-AUDIT-001' -Severity 'LOW' `
            -Title ("Auditierung fuer viele Kategorien deaktiviert ({0})" -f $noAudit.Count) `
            -Recommendation 'Audit-Richtlinie anpassen (mind. Anmeldung, Kontenverwaltung, Richtlinienaenderung, Prozessaufrufe) - wichtig fuer Forensik.' | Out-Null
    } else {
        Add-Finding -Category 'Security' -Id 'SEC-AUDIT-001' -Severity 'OK' `
            -Title ("Auditrichtlinie konfiguriert (nicht ueberwachte Kategorien: {0})" -f $noAudit.Count) | Out-Null
    }
}

function Test-Certificates {
    $stores = @('Cert:\LocalMachine\My', 'Cert:\LocalMachine\Remote Desktop')
    $rows = @()
    foreach ($store in $stores) {
        try {
            $certs = @(Get-ChildItem -Path $store -ErrorAction SilentlyContinue)
            foreach ($c in $certs) {
                $days = [int]((New-TimeSpan -Start (Get-Date) -End $c.NotAfter).TotalDays)
                $rows += ("{0} | {1} | Gueltig bis {2} ({3} Tage) | Thumbprint {4}" -f $store, $c.Subject, $c.NotAfter.ToString('yyyy-MM-dd'), $days, $c.Thumbprint)
                if ($days -lt 0) {
                    Add-Finding -Category 'Security' -Id ("CERT-EXP-{0}" -f $c.Thumbprint.Substring(0, 8)) -Severity 'HIGH' `
                        -Title ("Zertifikat ABGELAUFEN: {0}" -f $c.Subject) `
                        -Evidence ("Speicher: {0} | Abgelaufen am: {1}" -f $store, $c.NotAfter.ToString('yyyy-MM-dd')) `
                        -Recommendation 'Zertifikat erneuern (RDP/LDAPS/HTTPS/Dienste koennen sonst Anmeldungen ablehnen).' | Out-Null
                } elseif ($days -lt 30) {
                    Add-Finding -Category 'Security' -Id ("CERT-SOON-{0}" -f $c.Thumbprint.Substring(0, 8)) -Severity 'MEDIUM' `
                        -Title ("Zertifikat laeuft in {0} Tagen ab: {1}" -f $days, $c.Subject) `
                        -Evidence ("Speicher: {0} | Gueltig bis: {1}" -f $store, $c.NotAfter.ToString('yyyy-MM-dd')) `
                        -Recommendation 'Zertifikat rechtzeitig erneuern und automatische Erneuerung einrichten.' | Out-Null
                }
            }
        } catch { }
    }
    if ($rows.Count -gt 0) {
        Save-Raw -Name 'Certificates' -Content ($rows -join "`r`n") -SubDir 'Commands' | Out-Null
    }
    $expiring = @($rows | Where-Object { $_ -match 'Gueltig bis .* \(-?\d+ Tage\)' })
    if (@($script:Findings | Where-Object { $_.Id -like 'CERT-*' }).Count -eq 0) {
        Add-Finding -Category 'Security' -Id 'CERT-OK' -Severity 'OK' `
            -Title ("Zertifikate OK ({0} geprueft, keine laufen in 30 Tagen ab)" -f $rows.Count) | Out-Null
    }
}

function Invoke-SecurityChecks {
    Invoke-Check -Category 'Security' -Name 'Windows Defender / Virenschutz' -Script { Test-Defender }
    Invoke-Check -Category 'Security' -Name 'Benutzerkontensteuerung (UAC)' -Script { Test-Uac }
    Invoke-Check -Category 'Security' -Name 'Lokale Administratoren' -Script { Test-LocalAdmins }
    Invoke-Check -Category 'Security' -Name 'Gastkonto & Benutzerkonten' -Script { Test-GuestAndUsers }
    Invoke-Check -Category 'Security' -Name 'LSASS & Zugangsdatenschutz' -Script { Test-LSassAndCredentialProtection }
    Invoke-Check -Category 'Security' -Name 'Auditrichtlinie' -Script { Test-AuditPolicy }
    Invoke-Check -Category 'Security' -Name 'Zertifikate (Ablauf)' -Script { Test-Certificates }
}
