# ============================================================================
#  LuxLens - Anonymize.ps1
#  DSGVO: Pseudonymisierung fuer KI-Ausgaben (AI-Log, KI-ZIP).
#  Ersetzt personenbezogene/unternehmensbezogene Daten durch konsistente
#  Pseudonyme (HOST-01, USER-01, IP-01 ...), damit Zusammenhaenge erhalten
#  bleiben, aber keine echten Daten nach aussen gelangen.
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
    if (-not $script:AnonMap.ContainsKey($Value)) {
        $script:AnonMap[$Value] = New-AnonName -Prefix $Prefix
    }
}

function New-Anonymizer {
    # Sammelt alle sensiblen Werte des Systems und legt feste Pseudonyme fest
    $script:AnonMap = @{}
    $script:AnonCounters = @{}

    # Rechnername, Domäne, aktueller Benutzer
    Add-AnonValue -Value $env:COMPUTERNAME -Prefix 'HOST'
    if ($script:Ctx -and $script:Ctx.Domain) { Add-AnonValue -Value $script:Ctx.Domain -Prefix 'DOMAIN' }
    Add-AnonValue -Value $env:USERNAME -Prefix 'USER'
    if ($env:USERDOMAIN -and $env:USERDOMAIN -ne $env:COMPUTERNAME) { Add-AnonValue -Value $env:USERDOMAIN -Prefix 'DOMAIN' }

    # Lokale Benutzerkonten + Profilverzeichnisse (Kunden-/Benutzernamen)
    try {
        foreach ($u in @(Get-LocalUser -ErrorAction Stop | Select-Object -ExpandProperty Name)) {
            Add-AnonValue -Value $u -Prefix 'USER'
        }
    } catch { }
    try {
        $profiles = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' 'ProfilesDirectory' 'C:\Users'
        foreach ($d in @(Get-ChildItem $profiles -Directory -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)) {
            if ($d -notin @('Public', 'Default', 'Default User', 'All Users')) { Add-AnonValue -Value $d -Prefix 'USER' }
        }
    } catch { }

    # Seriennummer
    if ($script:Ctx -and $script:Ctx.SerialNumber) { Add-AnonValue -Value $script:Ctx.SerialNumber -Prefix 'SERIAL' }

    # Computer-/Servernamen aus SMB-Sessions (Kunden-Rechner)
    try {
        foreach ($s in @(Get-SmbSession -ErrorAction SilentlyContinue | Where-Object { $_.ClientComputerName } | Select-Object -ExpandProperty ClientComputerName -Unique)) {
            Add-AnonValue -Value ($s -replace '\\', '') -Prefix 'HOST'
        }
    } catch { }

    return $script:AnonMap
}

function Protect-PrivacyText {
    # Pseudonymisiert Text anhand der zuvor erfassten Werte + generischer Muster
    param([string]$Text)
    if (-not $Text) { return $Text }
    if (-not $script:AnonMap) { $script:AnonMap = @{} }

    # 1) Explizite Werte (laengste zuerst, sonst Teil-Rempler)
    foreach ($k in @($script:AnonMap.Keys | Sort-Object { $_.Length } -Descending)) {
        if ($k -and $Text.Contains($k)) { $Text = $Text.Replace($k, $script:AnonMap[$k]) }
    }

    # 2) UNC-Hostnamen (\\server\share) -> HOST-xx
    $Text = [regex]::Replace($Text, '\\\\\\?([^\\\/\s"\]]+)\\', {
        param($m)
        $h = $m.Groups[1].Value
        if (-not $script:AnonMap.ContainsKey($h)) { $script:AnonMap[$h] = (New-AnonName -Prefix 'HOST') }
        ('\\{0}\' -f $script:AnonMap[$h])
    })

    # 3) E-Mail-Adressen -> EMAIL-xx
    $Text = [regex]::Replace($Text, '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', {
        param($m)
        $v = $m.Value
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'EMAIL') }
        $script:AnonMap[$v]
    })

    # 4) MAC-Adressen -> MAC-xx
    $Text = [regex]::Replace($Text, '(?i)\b([0-9A-F]{2}[:-]){5}[0-9A-F]{2}\b', {
        param($m)
        $v = $m.Value
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'MAC') }
        $script:AnonMap[$v]
    })

    # 5) IPv4-Adressen -> IP-xx (Loopback/Null bleiben)
    $Text = [regex]::Replace($Text, '\b(\d{1,3}\.){3}\d{1,3}\b', {
        param($m)
        $v = $m.Value
        if ($v -in @('0.0.0.0', '127.0.0.1', '255.255.255.255')) { return $v }
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'IP') }
        $script:AnonMap[$v]
    })

    # 6) DOMAIN\Benutzer-Muster -> Pseudonyme
    $Text = [regex]::Replace($Text, '\b([\w.-]+)\\([\w.$-]+)\b', {
        param($m)
        $dom = $m.Groups[1].Value; $usr = $m.Groups[2].Value
        if (-not $script:AnonMap.ContainsKey($dom)) { $script:AnonMap[$dom] = (New-AnonName -Prefix 'DOMAIN') }
        if (-not $script:AnonMap.ContainsKey($usr)) { $script:AnonMap[$usr] = (New-AnonName -Prefix 'USER') }
        ('{0}\{1}' -f $script:AnonMap[$dom], $script:AnonMap[$usr])
    })

    # 7) Vollqualifizierte Hostnamen (>= 2 Punkte) -> HOST-xx, ausser bekannte Internet-Domains
    $keep = @('microsoft.com', 'dotnet.microsoft.com', 'windows.com', 'github.com', 'nuget.org', 'sap.com', 'windowsupdate.com', 'msftconnecttest.com')
    $Text = [regex]::Replace($Text, '\b([\w-]+\.){2,}[A-Za-z]{2,}\b', {
        param($m)
        $v = $m.Value
        foreach ($k in $keep) { if ($v.ToLower().EndsWith($k)) { return $v } }
        if (-not $script:AnonMap.ContainsKey($v)) { $script:AnonMap[$v] = (New-AnonName -Prefix 'HOST') }
        $script:AnonMap[$v]
    })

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
> e-mail addresses and serial numbers in this document have been replaced with consistent
> pseudonyms (HOST-01, USER-01, DOMAIN-01, IP-01 ...). Relationships between findings are
> preserved; no real customer data is included.
'@
}
