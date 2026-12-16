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
Add-AnonValue -Value 'AD' -Prefix 'DOMAIN'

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
Registry: HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full -> Release: 528049
Datei: C:\Program Files (x86)\SAP Business One\SAP Business One.exe
Profil: C:\Users\sebastian.meyer\AppData\Local\Temp\2
Kurzpfad: C:\Users\ADMINI~1\AppData\Local\Temp\2
Startgeraet: \Device\HarddiskVolume2
Aufgabe: \Microsoft\Office\Office Actions Server
SAP Business One.exe, Version: 10.0.220.0 hat die Interaktion beendet
Produkt-ID: 00429-80522-16734-AA818
Thumbprint: 14C58DAF4F969DAEF5D0FECEA1FEB6988A596048
Bericht-ID: 7bb142d2-9c92-4367-96c2-89c4e144849f
Lokale Administratoren: 2 (WORKGROUP\Administrator, WORKGROUP\Guest)
Gruppe: AD\jsmith
ID: SQL-MEM-BARTENDER / Datei: SQL_Backups_BARTENDER.txt
missing index/2/[Datastore].[dbo].[BtSubStrings]
optimize for ad hoc workloads|0
Deep: AD replication & hygiene
NtpServer: time.windows.com,0x8 und intern.firma.local,0x9
Process: Licensing.Service und BtSystem.Service
Fix2: Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\RDP-Tcp' -Name KeepAliveEnable -Value 1
rdp-tcp#69        sebastian.meyer     26  Aktiv
"@

$out = Protect-PrivacyText -Text $sample
Write-Host '--- Anonymisierter Text ---'
Write-Host $out
Write-Host ''
Write-Host '--- Luecken-Check (alles muss False sein) ---'
foreach ($pat in @('DC01','ts1','sebastian','699525509','92 f2','92:F2','BARTENDER','Datastore','BtSubStrings','WORKGROUP','172\.16\.1\.25','TESTSERIAL','00429','14C58DAF','7bb142d2','ADMINI~','jsmith','intern\.firma','AD replication')) {
    $hit = $out -match $pat
    Write-Host ('  {0,-28}: {1}' -f "'$pat'", $hit)
}
Write-Host ('  {0,-28}: {1}' -f "'Administrator' (Wort)", ($out -cmatch '\bAdministrator\b'))
Write-Host ('  {0,-28}: {1}' -f "kaputtes Wort 'USER-xxen'", ($out -match 'USER-\d+en'))

Write-Host ''
Write-Host '--- Funktions-Check (alles muss True sein) ---'
Write-Host ('  {0,-30}: {1}' -f 'Registry-Pfad unversehrt', ($out -match 'HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Lsa'))
Write-Host ('  {0,-30}: {1}' -f 'Fix-Befehl unversehrt', ($out -match "Set-ItemProperty -Path 'HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Lsa'"))
Write-Host ('  {0,-30}: {1}' -f 'NET-Framework-Pfad unversehrt', ($out -match 'HKLM:\\SOFTWARE\\Microsoft\\NET Framework Setup\\NDP\\v4\\Full'))
Write-Host ('  {0,-30}: {1}' -f 'SAP-Pfad unversehrt', ($out -match 'C:\\Program Files \(x86\)\\SAP Business One\\SAP Business One\.exe'))
Write-Host ('  {0,-30}: {1}' -f 'Task-Pfad unversehrt', ($out -match '\\Microsoft\\Office\\Office Actions Server'))
Write-Host ('  {0,-30}: {1}' -f 'Startgeraet unversehrt', ($out -match '\\Device\\HarddiskVolume2'))
Write-Host ('  {0,-30}: {1}' -f 'Version bleibt lesbar', ($out -match 'Version: 10\.0\.220\.0'))
Write-Host ('  {0,-30}: {1}' -f 'Profilpfad-Struktur erhalten', ($out -match 'C:\\Users\\USER-\d+\\AppData\\Local\\Temp\\2'))
Write-Host ('  {0,-30}: {1}' -f 'Kurzpfad-Struktur erhalten', ($out -match 'Kurzpfad: C:\\Users\\USER-\d+\\AppData'))
Write-Host ('  {0,-30}: {1}' -f 'Pseudonyme vorhanden', ($out -match 'HOST-0|USER-0|IP-0'))
Write-Host ('  {0,-30}: {1}' -f 'PROD-/THUMB-/REPORT-Pseudonym', ($out -match 'PROD-0|THUMB-0|REPORT-0'))
Write-Host ('  {0,-30}: {1}' -f 'Loopback bleibt', ($out -match '127\.0\.0\.1'))
Write-Host ('  {0,-30}: {1}' -f 'Well-known SID bleibt', ($out -match 'S-1-5-32-544'))
Write-Host ('  {0,-30}: {1}' -f '"ad hoc" bleibt', ($out -match 'optimize for ad hoc workloads'))
Write-Host ('  {0,-30}: {1}' -f 'time.windows.com bleibt', ($out -match 'time\.windows\.com'))
Write-Host ('  {0,-30}: {1}' -f 'Licensing.Service bleibt', ($out -match 'Licensing\.Service'))
Write-Host ('  {0,-30}: {1}' -f 'SQL-MEM-APP-01 (ID ersetzt)', ($out -match 'SQL-MEM-APP-01'))
Write-Host ('  {0,-30}: {1}' -f 'SQL_Backups_APP-01.txt ersetzt', ($out -match 'SQL_Backups_APP-01\.txt'))
Write-Host ('  {0,-30}: {1}' -f 'Quotierter Pfad unversehrt', ($out -match "Terminal Server\\RDP-Tcp"))
Write-Host ('  {0,-30}: {1}' -f 'Quot. Pfad-Gesamt unversehrt', ($out -match "'HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Terminal Server\\RDP-Tcp' -Name KeepAliveEnable"))

Write-Host ''
Write-Host '--- Kuerzung an Token-Grenzen (Cut-AtToken) ---'
$long = 'rdp-tcp#60  USER-20  30  Aktiv | rdp-tcp#61  sebastian.meyer  31  Aktiv | rdp-tcp#62  USER-22  32  Aktiv'
$cut = Cut-AtToken -Text $long -Max 55
Write-Host ('  Schnitt: {0}' -f $cut)
Write-Host ('  kein halber Name sichtbar: {0}' -f ($cut -notmatch 'sebastian\.|sebastian$|meyer|\.me'))
