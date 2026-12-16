# ============================================================================
#  LuxLens - Anonymize.ps1
#  DSGVO: Pseudonymisierung fuer KI-Ausgaben (AI-Log, KI-ZIP).
#  Ersetzt personenbezogene/unternehmensbezogene Daten durch konsistente
#  Pseudonyme (HOST-01, USER-01, IP-01 ...). Zusammenhaenge bleiben erhalten,
#  aber es gelangen keine echten Daten nach aussen.
#
#  Reihenfolge ist wichtig:
#   1) explizite Werte (wortbegrenzt, gross/klein-unabhaengig)
#   2) Pfade schuetzen (Registry/Dateipfade duerfen NICHT zerlegt werden)
#   3) generische Muster: SIDs, MACs, IPs, E-Mails, UNC-Hosts, Benutzerzeilen
#   4) Pfade wiederherstellen
# ============================================================================

$script:AnonMap = $null
$script:AnonCounters = $null

function New-AnonName {
    param([string]$Prefix)
    if (-not $script:AnonCounters) { $script:AnonCounters = @{} }
    if (-not $script:AnonCounters.ContainsKey($Prefix)) { $script:AnonCounters[$Prefix] = 0 }
    $script:AnonCounters[$Prefix] = 1 + $script:AnonCounters[$Prefix]
    return ("{0}-{1:D2}" -f $Prefix, $script:AnonCounters[$Prefix])
}

function Add-AnonValue {
    param([string]$Value, [string]$Prefix)
    if (-not $Value -or $Value.Length -lt 2) { return }
    if (-not $script:AnonMap) { $script:AnonMap = @{} }
    # gross/klein-unabhaengig: "Administrator" und "administrator" teilen
    # sich EIN Pseudonym, damit Zusammenhaenge im Bericht erhalten bleiben
    foreach ($k in @($script:AnonMap.Keys)) {
        if ($k -and $k.Equals($Value, [StringComparison]::OrdinalIgnoreCase)) { return }
    }
    $script:AnonMap[$Value] = New-AnonName -Prefix $Prefix
}

function New-Anonymizer {
    # Sammelt alle sensiblen Werte des Systems und legt feste Pseudonyme fest
    # (additiv: kann mehrfach aufgerufen werden, ohne bereits vergebene Pseudonyme zu verlieren)
    if (-not $script:AnonMap) { $script:AnonMap = @{} }
    if (-not $script:AnonCounters) { $script:AnonCounters = @{} }

    # Rechnername, Domäne, aktueller Benutzer (beide Schreibweisen)
    foreach ($h in @($env:COMPUTERNAME, $env:COMPUTERNAME.ToLower())) { Add-AnonValue -Value $h -Prefix 'HOST' }
    if ($script:Ctx -and $script:Ctx.Domain) {
        foreach ($d in @($script:Ctx.Domain, $script:Ctx.Domain.ToLower())) { Add-AnonValue -Value $d -Prefix 'DOMAIN' }
    }
    foreach ($u in @($env:USERNAME, $env:USERNAME.ToLower())) { Add-AnonValue -Value $u -Prefix 'USER' }
    if ($env:USERDOMAIN -and $env:USERDOMAIN -ne $env:COMPUTERNAME) { Add-AnonValue -Value $env:USERDOMAIN -Prefix 'DOMAIN' }

    # Lokale Benutzerkonten + Profilverzeichnisse (Kunden-/Benutzernamen), inkl. Kleinschreibung
    try {
        foreach ($u in @(Get-LocalUser -ErrorAction Stop | Select-Object -ExpandProperty Name)) {
            Add-AnonValue -Value $u -Prefix 'USER'
            Add-AnonValue -Value $u.ToLower() -Prefix 'USER'
        }
    } catch { }
    try {
        $profiles = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' 'ProfilesDirectory' 'C:\Users'
        foreach ($d in @(Get-ChildItem $profiles -Directory -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)) {
            if ($d -notin @('Public', 'Default', 'Default User', 'All Users')) {
                Add-AnonValue -Value $d -Prefix 'USER'
                Add-AnonValue -Value $d.ToLower() -Prefix 'USER'
            }
        }
    } catch { }

    # Seriennummer
    if ($script:Ctx -and $script:Ctx.SerialNumber) { Add-AnonValue -Value $script:Ctx.SerialNumber -Prefix 'SERIAL' }

    # Bekannte Kontonamen (auch wenn sie lokal anders heissen - erscheinen in Ausgaben)
    foreach ($u in @('Administrator', 'Guest', 'DefaultAccount', 'WDAGUtilityAccount', 'krbtgt', 'HomeGroupUser$')) {
        Add-AnonValue -Value $u -Prefix 'USER'
        Add-AnonValue -Value $u.ToLower() -Prefix 'USER'
    }

    # Computer-/Servernamen aus SMB-Sessions (Kunden-Rechner)
    try {
        foreach ($s in @(Get-SmbSession -ErrorAction SilentlyContinue | Where-Object { $_.ClientComputerName } | Select-Object -ExpandProperty ClientComputerName -Unique)) {
            Add-AnonValue -Value ($s -replace '\\', '') -Prefix 'HOST'
            Add-AnonValue -Value (($s -replace '\\', '').ToLower()) -Prefix 'HOST'
        }
    } catch { }

    # SQL-Instanz- und Datenbanknamen (Kundenumfeld: z.B. BARTENDER, Datastore)
    try {
        foreach ($i in @(Get-SqlInstances)) {
            if ($i -and $i.Name -and $i.Name -ne 'MSSQLSERVER') {
                Add-AnonValue -Value $i.Name -Prefix 'APP'
                Add-AnonValue -Value $i.Name.ToLower() -Prefix 'APP'
            }
        }
    } catch { }
    try {
        if ((Get-CommandSafe 'sqlcmd.exe') -and @($script:SqlInstances).Count -gt 0) {
            foreach ($i in $script:SqlInstances) {
                $r = Invoke-SqlQuery -InstanceName $i.Name -Query 'SET NOCOUNT ON; SELECT name FROM sys.databases' -TimeoutSec 30
                if ($r -and $r.Ok) {
                    foreach ($db in $r.Data) {
                        $n = $db.Trim()
                        if ($n -and $n -notin @('master', 'model', 'msdb', 'tempdb')) {
                            Add-AnonValue -Value $n -Prefix 'DB'
                            Add-AnonValue -Value $n.ToLower() -Prefix 'DB'
                            # Tabellennamen des Kundenschemas (z.B. BtSubStrings)
                            try {
                                $safe = $n -replace '\]', ']]'
                                $t = Invoke-SqlQuery -InstanceName $i.Name -Query ("SET NOCOUNT ON; SELECT TOP 200 name FROM [{0}].sys.tables" -f $safe) -TimeoutSec 30
                                if ($t -and $t.Ok) {
                                    foreach ($tn in $t.Data) {
                                        $tn = ([string]$tn).Trim()
                                        if ($tn) { Add-AnonValue -Value $tn -Prefix 'DB' }
                                    }
                                }
                            } catch { }
                        }
                    }
                }
            }
        }
    } catch { }

    return $script:AnonMap
}

function ConvertTo-PseudoPart {
    # Ein Teil eines DOMAENE\Benutzer-Paares: nur echte Werte ersetzen,
    # Pfade, Pseudonyme und Strukturteile bleiben erhalten
    param([string]$Part, [string]$Prefix)
    if (-not $Part) { return $Part }
    $pseudo = '(HOST|USER|DOMAIN|IP|MAC|EMAIL|SID|SERIAL|APP|DB|PROD|THUMB|REPORT)-\d+'
    if ($Part -match ('^' + $pseudo + '$')) { return $Part }
    if ($Part -match $pseudo) { return $Part }   # Pfadsegment mit bereits ersetzen Namen
    if ($script:AnonPathWords -contains $Part) { return $Part }
    foreach ($w in @($script:AnonPathPrefixes)) {
        if ($Part.StartsWith($w, [StringComparison]::OrdinalIgnoreCase)) { return $Part }
    }
    foreach ($k in @($script:AnonMap.Keys)) {
        if ($k -and $k.Equals($Part, [StringComparison]::OrdinalIgnoreCase)) { return [string]$script:AnonMap[$k] }
    }
    $script:AnonMap[$Part] = (New-AnonName -Prefix $Prefix)
    return [string]$script:AnonMap[$Part]
}

function Protect-PrivacyText {
    param([string]$Text)
    if (-not $Text) { return $Text }
    if (-not $script:AnonMap) { $script:AnonMap = @{} }

    # 0) Feste Wortgruppen schuetzen - sie duerfen nicht in Einzelteile zerfallen,
    #    wenn ein Map-Schluessel (z.B. die Domae "AD") mittendrin vorkommt
    $script:AnonPhraseMap = @{}
    $phraseNo = 0
    foreach ($ph in @('ad hoc', 'in vitro', 'de facto', 'per se', 'vice versa')) {
        $key = "~~LXQ$phraseNo~~"
        $phraseNo = 1 + $phraseNo
        $script:AnonPhraseMap[$key] = $ph
        $Text = [regex]::Replace($Text, ('(?i)\b' + [regex]::Escape($ph) + '\b'), $key)
    }

    # 1) Explizite Werte - wortbegrenzt und gross/klein-unabhaengig,
    #    damit "TS1" auch "ts1" und "Administrator" nicht "Administratoren" zerstoert.
    #    Bindestrich/Unterstrich gelten NICHT als Wortgrenze: sonst bleiben Werte in
    #    IDs und Dateinamen ("SQL-MEM-BARTENDER", "SQL_Backups_BARTENDER.txt")
    #    unersetzte stehen - das waere ein DSGVO-Leck.
    foreach ($k in @($script:AnonMap.Keys | Sort-Object { $_.Length } -Descending)) {
        if ($k -and $k.Length -ge 2) {
            $pattern = '(?<![A-Za-z0-9])' + [regex]::Escape($k) + '(?![A-Za-z0-9])'
            $Text = [regex]::Replace($Text, $pattern, [string]$script:AnonMap[$k], 'IgnoreCase')
        }
    }

    # 2) Pfade schuetzen (Registry-/Dateipfade duerfen nicht in DOMAENE\Benutzer zerlegt werden)
    $script:AnonPathMap = @{}
    $script:AnonPathCount = 0
    # 2c) Quotierte Pfade in Fix-Befehlen zuerst (duerfen Leerzeichen enthalten)
    foreach ($q in @("'", '"')) {
        $Text = [regex]::Replace($Text, ([regex]::Escape($q) + '((?:[A-Za-z]:\\|HK[A-Za-z]{2,4}:\\|HKEY_[A-Z_]+\\)[^' + [regex]::Escape($q) + ']*)' + [regex]::Escape($q)), {
            param($m)
            $key = "~~LXP$($script:AnonPathCount)~~"
            $script:AnonPathCount = 1 + $script:AnonPathCount
            $script:AnonPathMap[$key] = $m.Value
            $key
        })
    }
    # 2a) Dateipfade mit Erweiterung (duerfen Leerzeichen enthalten)
    $Text = [regex]::Replace($Text, '(?i)[A-Za-z]:\\[^\r\n"''<>|]*?\.(exe|dll|sys|log|txt|ini|dat|json|xml|ps1|cfg|config|msi|msu|cab|vbs|bat|cmd|evt|etl|dmp|md|edb|old|bak)\b', {
        param($m)
        $key = "~~LXP$($script:AnonPathCount)~~"
        $script:AnonPathCount = 1 + $script:AnonPathCount
        $script:AnonPathMap[$key] = $m.Value
        $key
    })
    # 2b) uebrige Pfade (Registry, Verzeichnisse) - UNC-Hostnamen NICHT schuetzen,
    #     damit sie in Schritt 3 pseudonymisiert werden koennen
    $Text = [regex]::Replace($Text, '(?i)[A-Za-z]:\\[^\s"''<>|]*', {
        param($m)
        $key = "~~LXP$($script:AnonPathCount)~~"
        $script:AnonPathCount = 1 + $script:AnonPathCount
        $script:AnonPathMap[$key] = $m.Value
        $key
    })

    # 3) Generische Muster
    # Windows-Produkt-IDs (5-5-5-5), Zertifikat-Thumbprints, WER-Bericht-IDs
    # (Kunden-/Geraete-Identifier)
    $Text = [regex]::Replace($Text, '(?i)\b[0-9a-z]{5}-[0-9a-z]{5}-[0-9a-z]{5}-[0-9a-z]{5}(-[0-9a-z]{5})?\b', {
        param($m)
        $v = $m.Value
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'PROD') }
        $script:AnonMap[$v]
    })
    $Text = [regex]::Replace($Text, '(?i)\b[0-9a-f]{40}\b', {
        param($m)
        $v = $m.Value
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'THUMB') }
        $script:AnonMap[$v]
    })
    $Text = [regex]::Replace($Text, '(?i)((?:Bericht|Report)[- ]?ID:\s*)([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})', {
        param($m)
        $v = $m.Groups[2].Value
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'REPORT') }
        ($m.Groups[1].Value + $script:AnonMap[$v])
    })

    # SIDs (Domänen-SIDs S-1-5-21-... sind eindeutige Kunden-Identifier;
    #      bekannte SIDs wie S-1-5-32 bleiben erhalten)
    $Text = [regex]::Replace($Text, '(?i)\bS-1-5-21-[0-9\-]+\b', {
        param($m)
        $v = $m.Value
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'SID') }
        $script:AnonMap[$v]
    })

    # MAC-Adressen (Doppelpunkt/Bindestrich UND Leerzeichen wie in route print)
    $Text = [regex]::Replace($Text, '(?i)\b([0-9A-F]{2}[:\-]){5}[0-9A-F]{2}\b', {
        param($m)
        $v = $m.Value
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'MAC') }
        $script:AnonMap[$v]
    })
    $Text = [regex]::Replace($Text, '(?i)\b[0-9a-f]{2}( [0-9a-f]{2}){5}\b', {
        param($m)
        $v = $m.Value
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'MAC') }
        $script:AnonMap[$v]
    })

    # E-Mail-Adressen
    $Text = [regex]::Replace($Text, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', {
        param($m)
        $v = $m.Value
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'EMAIL') }
        $script:AnonMap[$v]
    })

    # IPv4-Adressen (Loopback/Null bleiben; Versionsangaben wie "Version: 10.0.220.0"
    # sind keine IPs und duerfen fuer die Fehlersuche lesbar bleiben)
    $Text = [regex]::Replace($Text, '\b(\d{1,3}\.){3}\d{1,3}\b', {
        param($m)
        $v = $m.Value
        if ($v -in @('0.0.0.0', '127.0.0.1', '255.255.255.255')) { return $v }
        $start = [Math]::Max(0, $m.Index - 12)
        $before = $Text.Substring($start, $m.Index - $start)
        if ($before -match '(?i)version[:=]?\s*$') { return $v }
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'IP') }
        $script:AnonMap[$v]
    })

    # UNC-Hostnamen (\\server - auch OHNE abschliessenden Backslash)
    $Text = [regex]::Replace($Text, '(?<b>\\\\+)(?<h>[^\\\/\s"\]]+)', {
        param($m)
        $h = $m.Groups['h'].Value
        if ($h -match '^(HOST|USER|DOMAIN|IP|MAC|EMAIL|SID|SERIAL|APP|DB)-\d+$') { return $m.Value }
        if (-not $script:AnonMap.ContainsKey($h)) { $script:AnonMap[$h] = (New-AnonName -Prefix 'HOST') }
        ($m.Groups['b'].Value + $script:AnonMap[$h])
    })
    # Benutzerspalte in Sitzungsausgaben (qwinsta: "rdp-tcp#69  sebastian.xyz  26  Aktiv")
    $Text = [regex]::Replace($Text, '(rdp-tcp#\d+\s*>?\s*)([A-Za-z][\w.\-]{0,30})', {
        param($m)
        $u = $m.Groups[2].Value
        if ($u -match '^(HOST|USER|DOMAIN|IP|MAC|EMAIL|SID|SERIAL|APP|DB)-\d+$') { return $m.Value }
        if (-not $script:AnonMap.ContainsKey($u)) { $script:AnonMap[$u] = (New-AnonName -Prefix 'USER') }
        ($m.Groups[1].Value + $script:AnonMap[$u])
    })

    # SQL-Objektnamen in Katalogreferenzen (Kundenschema: [DB-01].[dbo].[BtSubStrings])
    $Text = [regex]::Replace($Text, '(\[DB-\d+\]\.\[dbo\]\.\[)([A-Za-z0-9_#@$-]+)(\])', {
        param($m)
        $t = $m.Groups[2].Value
        if (-not $script:AnonMap.ContainsKey($t)) { $script:AnonMap[$t] = (New-AnonName -Prefix 'DB') }
        ($m.Groups[1].Value + [string]$script:AnonMap[$t] + $m.Groups[3].Value)
    })

    # DOMAENE\Benutzer-Muster (Pfade sind bereits geschuetzt) - jeder Teil fuer
    # sich betrachtet: so bleiben Pfade/Pseudonyme intakt, aber echte Werte
    # (auch reine Benutzernamen neben einer bereits ersetzen Domae) werden erfasst
    $script:AnonPathWords = @('x86', 'Files', 'Program', 'Windows', 'Users', 'System', 'SAP', 'Microsoft', 'NTDS', 'MSSQL', 'Common', 'Source', 'Recovery', 'Current', 'One', 'Business', 'Data', 'Bin', 'Log', 'Logs', 'Temp', 'Setup', 'Install', 'Shared', 'System32', 'Server', 'Client', 'Terminal', 'Licensing', 'Framework', 'Policies', 'Software', 'Classes', 'Control', 'Parameters', 'Services', 'Run', 'RunOnce', 'Explorer', 'Shell', 'AppData', 'Local', 'Roaming', 'ProgramData', 'Wow6432Node', 'CurrentVersion', 'NT', 'NDP', 'NET', 'Full', 'v2', 'v3', 'v4', 'v2.0', 'v3.0', 'v3.5', 'v4.0', 'v4.5', 'v4.6', 'v4.7', 'v4.8', 'Netlogon', 'SYSVOL', 'Synchronization', 'SynchronizeTime', 'RawExports', 'DeepScan', 'Commands', 'EventLogs', 'Timeline', 'SQL', 'Public', 'Default', 'Benutzer', 'Jeder', 'Everyone', 'Administratoren', 'Administrators', 'Domänen-Admins', 'Domänenbenutzer')
    $script:AnonPathPrefixes = @('MSSQL', 'SQLAgent', 'CurrentControlSet', 'CurrentVersion', 'ProgramFiles', 'SysWOW64', 'System32', 'Wow6432Node', 'HarddiskVolume', 'ProgramData', 'NETLOGON', 'SYSVOL', 'AppData', 'Synchronization', 'Domänen', 'Administratoren', 'Administrators')
    $Text = [regex]::Replace($Text, '\b([\w.-]+)\\([\w.$-]+)\b', {
        param($m)
        # Bestandteile echter Pfade ("\Microsoft\Office\...", "\Device\HarddiskVolume2")
        # bleiben strukturell - personenbezogene Segmente setzen spaeter die
        # Pfad-Segmente-Sauberung (Schritt 4) bzw. das Punkt-Namen-Muster
        if ($m.Index -gt 0 -and $Text[$m.Index - 1] -eq [char]'\') { return $m.Value }
        $domOut = ConvertTo-PseudoPart -Part $m.Groups[1].Value -Prefix 'DOMAIN'
        $usrOut = ConvertTo-PseudoPart -Part $m.Groups[2].Value -Prefix 'USER'
        if ($domOut -eq $m.Groups[1].Value -and $usrOut -eq $m.Groups[2].Value) { return $m.Value }
        ('{0}\{1}' -f $domOut, $usrOut)
    })

    # Vollqualifizierte Hostnamen (>= 2 Punkte), bekannte Internet-Domains bleiben.
    # ZUERST, damit z.B. "time.windows.com" nicht vom Punkt-Namen-Muster in
    # "USER-xx.com" zerlegt wird
    $keep = @('microsoft.com', 'dotnet.microsoft.com', 'windows.com', 'github.com', 'nuget.org', 'sap.com', 'windowsupdate.com', 'msftconnecttest.com', 'qemu.org')
    $Text = [regex]::Replace($Text, '\b([\w-]+\.){2,}[A-Za-z]{2,}\b', {
        param($m)
        $v = $m.Value
        foreach ($k in $keep) { if ($v.ToLower().EndsWith($k)) { return $v } }
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'HOST') }
        $script:AnonMap[$v]
    })

    # Namen mit Punkt (z.B. "sebastian.meyer") - NICHT bei Dateiendungen/SQL-Katalognamen,
    # nicht bei Bestandteilen von FQDNs (die bleiben fuer die FQDN-Regel/Keep-Liste)
    $extBlacklist = @('exe', 'dll', 'sys', 'log', 'txt', 'md', 'json', 'xml', 'ini', 'cfg', 'config', 'ps1', 'msi', 'msu', 'cab', 'vbs', 'bat', 'cmd', 'evt', 'etl', 'dmp', 'edb', 'old', 'bak', 'dat', 'drv', 'com', 'vxd', 'ocx', 'tlb', 'net', 'org', 'gov', 'edu', 'sys', 'dbo', 'msdb', 'master', 'model', 'tempdb', 'local', 'lan', 'srv', 'inc', 'service', 'server', 'svc', 'host', 'provider', 'manager', 'client', 'helper', 'monitor', 'agent', 'app', 'api', 'sdk', 'console', 'core', 'tool', 'tools')
    $Text = [regex]::Replace($Text, '\b([A-Za-z][A-Za-z0-9_-]{1,30})\.([A-Za-z][A-Za-z0-9_-]{1,30})\b(?!\.[A-Za-z0-9_-])', {
        param($m)
        $a = $m.Groups[1].Value; $b = $m.Groups[2].Value
        if ($extBlacklist -contains $b.ToLower()) { return $m.Value }
        if ($extBlacklist -contains $a.ToLower()) { return $m.Value }
        $pseudo = '^(HOST|USER|DOMAIN|IP|MAC|EMAIL|SID|SERIAL|APP|DB)-\d+$'
        if ($a -match $pseudo -or $b -match $pseudo) { return $m.Value }
        $key = ('{0}.{1}' -f $a, $b)
        if (-not $script:AnonMap.ContainsKey($key)) { $script:AnonMap[$key] = (New-AnonName -Prefix 'USER') }
        $script:AnonMap[$key]
    })

    # 4) Pfade wiederherstellen - personenbezogene Segmente (Benutzerprofile,
    #    "vorname.nachname"-Ordner, bekannte Werte) werden dabei pseudonymisiert,
    #    die Pfadstruktur selbst bleibt erhalten (Fix-Befehle bleiben ausfuehrbar)
    foreach ($key in @($script:AnonPathMap.Keys)) {
        $p = [string]$script:AnonPathMap[$key]
        $seg = @($p -split '\\')
        $prev = ''
        for ($i = 0; $i -lt $seg.Count; $i++) {
            $s = $seg[$i]
            if ($s -match '^(HOST|USER|DOMAIN|IP|MAC|EMAIL|SID|SERIAL|APP|DB|PROD|THUMB|REPORT)-\d+$') { $prev = $s; continue }
            $hit = ''
            # a) Map-Treffer (Hostname, Kontonamen ...) - gross/klein-unabhaengig
            foreach ($k in @($script:AnonMap.Keys)) {
                if ($k.Length -ge 2 -and $s.Equals($k, [StringComparison]::OrdinalIgnoreCase)) { $hit = [string]$script:AnonMap[$k]; break }
            }
            # b) 8.3-Kurzform wie "ADMINI~1" dem passenden Map-Eintrag zuordnen
            if (-not $hit -and $s -match '^(.{1,6})~\d+$') {
                $short = $Matches[1]
                foreach ($k in @($script:AnonMap.Keys | Sort-Object)) {
                    if ($k.Length -gt $short.Length -and $k.StartsWith($short, [StringComparison]::OrdinalIgnoreCase)) { $hit = [string]$script:AnonMap[$k]; break }
                }
            }
            # c) Benutzerprofilordner ("C:\Users\<name>\...")
            if (-not $hit -and $prev -match '^(Users|Benutzer|Documents and Settings)$' -and $s -and $s -notmatch '^(Public|Default|Default User|All Users|desktop\.ini)$') {
                if (-not $script:AnonMap.ContainsKey($s)) { $script:AnonMap[$s] = (New-AnonName -Prefix 'USER') }
                $hit = [string]$script:AnonMap[$s]
            }
            # d) "vorname.nachname"-Segmente (Dateiendungen bleiben)
            if (-not $hit -and $s -match '^([A-Za-z][A-Za-z0-9_-]{1,30})\.([A-Za-z][A-Za-z0-9_-]{1,30})$' -and $extBlacklist -notcontains $Matches[2].ToLower()) {
                if (-not $script:AnonMap.ContainsKey($s)) { $script:AnonMap[$s] = (New-AnonName -Prefix 'USER') }
                $hit = [string]$script:AnonMap[$s]
            }
            if ($hit) { $seg[$i] = $hit; $prev = $hit } else { $prev = $s }
        }
        $p = ($seg -join '\')
        if ($Text.Contains($key)) { $Text = $Text.Replace($key, $p) }
    }
    $script:AnonPathMap = @{}

    # 5) Geschuetzte Wortgruppen wiederherstellen
    foreach ($key in @($script:AnonPhraseMap.Keys)) {
        if ($Text.Contains($key)) { $Text = $Text.Replace($key, [string]$script:AnonPhraseMap[$key]) }
    }
    $script:AnonPhraseMap = @{}

    return $Text
}

function Protect-PrivacyFile {
    # Pseudonymisiert eine Textdatei und schreibt sie an ein Ziel
    param([string]$SourcePath, [string]$DestinationPath)
    $ext = [System.IO.Path]::GetExtension($SourcePath).ToLower()
    if ($ext -in @('.txt', '.md', '.json', '.log', '.csv', '.xml', '.htm', '.html')) {
        $text = [IO.File]::ReadAllText($SourcePath, [System.Text.Encoding]::UTF8)
        $text = Protect-PrivacyText -Text $text
        $dir = Split-Path -Parent $DestinationPath
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [IO.File]::WriteAllText($DestinationPath, $text, (New-Object System.Text.UTF8Encoding $false))
    } else {
        $dir = Split-Path -Parent $DestinationPath
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Copy-Item -LiteralPath $SourcePath -Destination $DestinationPath -Force
    }
}

function Get-AnonymizationNote {
    return @'

> **Privacy note (GDPR):** All host names, user names, domains, IP and MAC addresses,
> SIDs, e-mail addresses, SQL instance/database names, product IDs, certificate
> thumbprints, report IDs and serial numbers in this document have been replaced with
> consistent pseudonyms (HOST-01, USER-01, DOMAIN-01, IP-01, SID-01, APP-01, DB-01,
> PROD-01, THUMB-01 ...). Relationships between findings are preserved; no real
> customer data is included. File/registry paths keep their structure so that fix
> commands remain usable; user names inside paths are pseudonymized.
'@
}
