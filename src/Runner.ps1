# ============================================================================
#  LuxLens - Runner.ps1
#  Fuehrt eine vollstaendige Analyse durch (CLI-Modus / Hintergrundprozess der GUI)
# ============================================================================

function Start-LuxLensAnalysis {
    [CmdletBinding()]
    param(
        [string[]]$Scope = @('All'),
        [int]$EventDays = 7,
        [int]$LogDays = 7,
        [string]$OutputPath,
        [switch]$Quick,
        [switch]$Zip,
        [switch]$NoOpen,
        [string]$LiveLogPath,
        [string]$LiveJsonlPath,
        [string]$ResultPath
    )

    $ErrorActionPreference = 'Continue'
    $script:StartTime = Get-Date

    # Kontextvariablen fuer die Check-Module
    $script:CtxQuick       = [bool]$Quick
    $script:CtxEventDays   = $EventDays
    $script:CtxLogDays     = $LogDays
    $script:CtxSapDetected = $false
    $script:SqlInstances   = @()
    $script:SapEnv         = $null
    if ($LiveLogPath)   { $script:WanLiveLog = $LiveLogPath }
    if ($LiveJsonlPath) { $script:WanLiveJsonl = $LiveJsonlPath }

    # Ausgabeverzeichnis
    if (-not $OutputPath) {
        $rootDir = $PSScriptRoot
        if (-not $rootDir) { $rootDir = $ScriptRoot }           # in der EXE gesetzt (ps2exe)
        if (-not $rootDir) { $rootDir = (Get-Location).Path }   # letzter Ausweg
        $OutputPath = Join-Path $rootDir 'Reports'
    }
    $stamp = (Get-Date).ToString('yyyyMMdd_HHmmss')
    $outDir = Join-Path $OutputPath ("{0}_{1}" -f $env:COMPUTERNAME, $stamp)
    $rawDir = Join-Path $outDir 'RawExports'
    foreach ($d in @($outDir, $rawDir)) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }

    Write-Section ('LuxLens v{0} - Windows-Analyse' -f $script:ToolVersion)
    Write-Log ("Rechner: {0} | Bereiche: {1} | Modus: {2} | Ausgabe: {3}" -f $env:COMPUTERNAME, ($Scope -join ', '), $(if ($Quick) { 'Schnell' } else { 'Voll' }), $outDir) 'INFO'

    if (-not (Test-IsAdmin)) {
        Write-Log 'HINWEIS: Ohne Administratorrechte sind viele Pruefungen eingeschraenkt!' 'WARN'
    }

    # Kontext ermitteln
    Write-Log 'Systemkontext wird ermittelt ...' 'INFO'
    $script:Ctx = Get-SystemContext
    $script:Ctx.RawDir = $rawDir
    $script:Ctx.OutDir = $outDir

    # Transkript
    $transcriptStarted = $false
    try {
        Start-Transcript -Path (Join-Path $outDir 'LuxLens_Transcript.log') -Force | Out-Null
        $transcriptStarted = $true
    } catch { }

    Write-Log ("Erkannt: {0} ({1}) | Domäne: {2} | RAM: {3} GB | Uptime: {4} Tage" -f $script:Ctx.OS, $script:Ctx.DomainRoleName, $script:Ctx.Domain, $script:Ctx.TotalRAM_GB, $script:Ctx.UptimeDays) 'INFO'

    # Allgemeine Rohdaten
    Write-Section 'ALLGEMEINE ROHDATEN'
    Write-Log 'Systeminformationen werden gesammelt ...' 'INFO'
    Invoke-External -Name 'systeminfo' -FilePath 'systeminfo.exe' -TimeoutSec 90 | Out-Null
    Invoke-External -Name 'tasklist_svc' -FilePath 'tasklist.exe' -Arguments @('/svc') -TimeoutSec 60 | Out-Null
    $hotfixes = @(Get-HotFix -ErrorAction SilentlyContinue | Sort-Object InstalledOn -Descending | Select-Object -First 25 | ForEach-Object {
        "{0} | {1} | {2} | {3}" -f $_.HotFixID, $_.Description, $_.InstalledOn, $_.InstalledBy
    })
    Save-Raw -Name 'Hotfixes' -Content ($hotfixes -join "`r`n") -SubDir 'Commands' | Out-Null

    # SAP-Umgebung frueh erkennen (wird fuer SQL-Bewertung verwendet)
    try {
        Write-Log 'SAP-Umgebung wird erkannt ...' 'INFO'
        Get-SapEnvironment | Out-Null
    } catch { }

    # Pruefungen
    Write-Section 'PRUEFUNGEN'
    $runAll   = ($Scope -contains 'All')
    if ($runSystem  = $runAll -or ($Scope -contains 'System'))    { Invoke-SystemChecks }
    if ($runEvent   = $runAll -or ($Scope -contains 'EventLog'))  { Invoke-EventLogChecks }
    if ($runAd      = $runAll -or ($Scope -contains 'AD') -or ($Scope -contains 'ActiveDirectory')) { Invoke-AdChecks }
    if ($runRdp     = $runAll -or ($Scope -contains 'RDP') -or ($Scope -contains 'RDS')) { Invoke-RdpChecks }
    if ($runSql     = $runAll -or ($Scope -contains 'SQL'))       { Invoke-SqlChecks }
    if ($runSap     = $runAll -or ($Scope -contains 'SAP'))       { Invoke-SapChecks }
    if ($runNetwork = $runAll -or ($Scope -contains 'Network'))   { Invoke-NetworkChecks }
    if ($runStorage = $runAll -or ($Scope -contains 'Storage'))   { Invoke-StorageChecks }
    if ($runSec     = $runAll -or ($Scope -contains 'Security'))  { Invoke-SecurityChecks }
    if ($runTasks   = $runAll -or ($Scope -contains 'Tasks'))     { Invoke-TasksServicesChecks }

    # Berichte
    Write-Section 'BERICHTE ERSTELLEN'
    $reportPath = Join-Path $outDir 'LuxLens_Bericht.md'
    $jsonPath   = Join-Path $outDir 'LuxLens_Bericht.json'
    $aiPath     = Join-Path $outDir 'LuxLens_KI-Log.md'

    Write-Log 'Markdown-Bericht wird geschrieben ...' 'INFO'
    Write-AiReport -Path $reportPath
    Write-Log 'JSON-Bericht wird geschrieben ...' 'INFO'
    Write-JsonReport -Path $jsonPath
    Copy-Item -LiteralPath $reportPath -Destination $aiPath -Force

    if ($transcriptStarted) {
        try { Stop-Transcript | Out-Null } catch { }
        $transcriptStarted = $false
    }

    $zipPath = $null
    if ($Zip) {
        Write-Log 'ZIP-Archiv wird erstellt ...' 'INFO'
        $zipPath = Join-Path $OutputPath ("{0}_{1}.zip" -f $env:COMPUTERNAME, $stamp)
        try {
            Compress-Archive -Path (Join-Path $outDir '*') -DestinationPath $zipPath -Force -ErrorAction Stop
            Write-Log ("ZIP erstellt: {0}" -f $zipPath) 'OK'
        } catch {
            Write-Log ("ZIP-Erstellung fehlgeschlagen: {0}" -f $_.Exception.Message) 'WARN'
            $zipPath = $null
        }
    }

    $dur = (Get-Date) - $script:StartTime
    Write-Log ("Analyse abgeschlossen in {0} Sekunden. Befunde: {1}" -f [math]::Round($dur.TotalSeconds, 0), @($script:Findings).Count) 'OK'
    Write-ConsoleSummary -ReportPath $reportPath -JsonPath $jsonPath

    # Ergebnis-Zusammenfassung fuer die GUI
    if ($ResultPath) {
        $bySev = @{}
        foreach ($f in @($script:Findings)) { $bySev[$f.Severity] = 1 + $bySev[$f.Severity] }
        $result = [pscustomobject]@{
            Success     = $true
            Hostname    = $env:COMPUTERNAME
            OutDir      = $outDir
            RawDir      = $rawDir
            ReportPath  = $reportPath
            JsonPath    = $jsonPath
            AiLogPath   = $aiPath
            ZipPath     = $zipPath
            DurationSec = [math]::Round($dur.TotalSeconds, 0)
            Findings    = @($script:Findings)
            Counts      = $bySev
            Checks      = @($script:CheckResults)
            RawFiles    = @($script:RawFiles)
        }
        try { Set-Content -LiteralPath $ResultPath -Value (ConvertTo-JsonSafe $result 8) -Encoding UTF8 } catch { }
    }

    if (-not $NoOpen -and -not $LiveLogPath) {
        try {
            if ($Host.Name -eq 'ConsoleHost') { Invoke-Item -Path $reportPath }
        } catch { }
    }
}
