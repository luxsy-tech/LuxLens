# DSGVO-Test des Anonymisierers: alle gefundenen Luecken muessen geschlossen sein
$ErrorActionPreference = 'Continue'
. .\src\Core.ps1
. .\src\Anonymize.ps1

$script:Ctx = [pscustomobject]@{ Domain = 'WORKGROUP'; SerialNumber = 'TESTSERIAL'; TotalRAM_GB = 16; CPUCores = 4 }
$null = New-Anonymizer
# So wie im echten Lauf: erkannte Werte in die Map aufnehmen (Testrechner = TS1, SQL = BARTENDER)
Add-AnonValue -Value 'TS1' -Prefix 'HOST'
Add-AnonValue -Value 'BARTENDER' -Prefix 'APP'
Add-AnonValue -Value 'Datastore' -Prefix 'DB'
Add-AnonValue -Value 'BtSubStrings' -Prefix 'DB'

$sample = @"
Anmeldeserver: \\DC01
Hostname  . . . : ts1
Zertifikat CN=ts1.WORKGROUP
Benutzer sebastian.meyer hat sich angemeldet
SID: S-1-5-21-699525509-226783533-1846855416-1134 und S-1-5-32-544
MAC 92 f2 31 3a bf 8b und 92:F2:31:3A:BF:8B
IP 172.16.1.25 und 127.0.0.1
Instanz BARTENDER DB Datastore Tabelle BtSubStrings
Pfad: HKLM:\SYSTEM\CurrentControlSet\Control\Lsa
Fix: Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name LmCompatibilityLevel -Value 5
Datei: C:\Program Files (x86)\SAP Business One\SAP Business One.exe
Lokale Administratoren: 2 (WORKGROUP\Administrator, WORKGROUP\Guest)
rdp-tcp#69        sebastian.meyer     26  Aktiv
"@

$out = Protect-PrivacyText -Text $sample
Write-Host '--- Anonymisierter Text ---'
Write-Host $out
Write-Host ''
Write-Host '--- Luecken-Check (alles muss False sein) ---'
foreach ($pat in @('DC01','ts1','sebastian','699525509','92 f2','92:F2','BARTENDER','Datastore','BtSubStrings','WORKGROUP','172\.16\.1\.25','TESTSERIAL')) {
    $hit = $out -match $pat
    Write-Host ("  '{0}': {1}" -f $pat, $hit)
}
Write-Host ("  'Administrator' (Wortanfang/-ende): {0}" -f ($out -cmatch '\bAdministrator\b'))
Write-Host ("  kaputtes Wort 'USER-xxen':        {0}" -f ($out -match 'USER-\d+en'))
Write-Host ''
Write-Host '--- Funktions-Check (alles muss True sein) ---'
Write-Host ("  Registry-Pfad unversehrt: {0}" -f ($out -match 'HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Lsa'))
Write-Host ("  Fix-Befehl unversehrt:    {0}" -f ($out -match "Set-ItemProperty -Path 'HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Lsa'"))
Write-Host ("  SAP-Pfad unversehrt:      {0}" -f ($out -match 'C:\\Program Files \(x86\)\\SAP Business One\\SAP Business One\.exe'))
Write-Host ("  Pseudonyme vorhanden:     {0}" -f ($out -match 'HOST-0|USER-0|IP-0|SID-0|MAC-0'))
Write-Host ("  Loopback bleibt:          {0}" -f ($out -match '127\.0\.0\.1'))
Write-Host ("  Well-known SID bleibt:    {0}" -f ($out -match 'S-1-5-32-544'))
