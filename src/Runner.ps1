# ============================================================================
#  LuxLens - Runner.ps1
#  Fuehrt eine vollstaendige Analysis durch (CLI-Modus / Backgroundprozess der GUI)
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
        [switch]$Deep,
        [switch]$Anonymize,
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

    Write-Section ('LuxLens v{0} - Windows Analysis' -f $script:ToolVersion)
    Write-Log ("Host: {0} | Areas: {1} | Mode: {2} | Output: {3}" -f $env:COMPUTERNAME, ($Scope -join ', '), $(if ($Quick) { 'Quick' } else { 'Full' }), $outDir) 'INFO'

    if (-not (Test-IsAdmin)) {
        Write-Log 'NOTE: Many checks are limited without administrator privileges!' 'WARN'
    }

    # Kontext ermitteln
    Write-Log 'Collecting system context ...' 'INFO'
    $script:Ctx = Get-SystemContext
    $script:Ctx.RawDir = $rawDir
    $script:Ctx.OutDir = $outDir

    # Transkript
    $transcriptStarted = $false
    try {
        Start-Transcript -Path (Join-Path $outDir 'LuxLens_Transcript.log') -Force | Out-Null
        $transcriptStarted = $true
    } catch { }

    Write-Log ("Detected: {0} ({1}) | Domain: {2} | RAM: {3} GB | Uptime: {4} days" -f $script:Ctx.OS, $script:Ctx.DomainRoleName, $script:Ctx.Domain, $script:Ctx.TotalRAM_GB, $script:Ctx.UptimeDays) 'INFO'

    # Allgemeine Rohdaten
    Write-Section 'GENERAL RAW DATA'
    Write-Log 'Collecting system information ...' 'INFO'
    Invoke-External -Name 'systeminfo' -FilePath 'systeminfo.exe' -TimeoutSec 90 | Out-Null
    Invoke-External -Name 'tasklist_svc' -FilePath 'tasklist.exe' -Arguments @('/svc') -TimeoutSec 60 | Out-Null
    $hotfixes = @(Get-HotFix -ErrorAction SilentlyContinue | Sort-Object InstalledOn -Descending | Select-Object -First 25 | ForEach-Object {
        "{0} | {1} | {2} | {3}" -f $_.HotFixID, $_.Description, $_.InstalledOn, $_.InstalledBy
    })
    Save-Raw -Name 'Hotfixes' -Content ($hotfixes -join "`r`n") -SubDir 'Commands' | Out-Null

    # SAP-Umgebung frueh erkennen (wird fuer SQL-Bewertung verwendet)
    try {
        Write-Log 'Detecting SAP environment ...' 'INFO'
        Get-SapEnvironment | Out-Null
    } catch { }

    # Pruefungen
    Write-Section 'CHECKS'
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
    if ($runPerf    = $runAll -or ($Scope -contains 'Perf'))      { Invoke-PerfDiagChecks }

    # Deep Scan: erweiterte Analysen (optional - Laufzeit laenger)
    if ($Deep) {
        Write-Section 'DEEP SCAN (extended analyses)'
        Invoke-DeepSystemChecks
        Invoke-DeepNetworkChecks
        Invoke-DeepStorageChecks
        Invoke-DeepApplicationChecks
        Invoke-DeepDirectoryChecks
    }

    # Berichte
    Write-Section 'GENERATING REPORTS'
    $reportPath = Join-Path $outDir 'LuxLens_Report.md'
    $jsonPath   = Join-Path $outDir 'LuxLens_Report.json'
    $aiPath     = Join-Path $outDir 'LuxLens_AI-Log.md'

    Write-Log 'Writing Markdown report ...' 'INFO'
    Write-AiReport -Path $reportPath
    Write-Log 'Writing JSON report ...' 'INFO'
    Write-JsonReport -Path $jsonPath

    # KI-Log: auf Wunsch DSGVO-konform pseudonymisiert (der lokale Bericht bleibt vollstaendig)
    $aiAnonymized = $false
    if ($Anonymize) {
        Write-Log 'Anonymizing data for the AI (GDPR) ...' 'INFO'
        $null = New-Anonymizer
        $aiText = Protect-PrivacyText -Text (Get-Content -LiteralPath $reportPath -Raw -Encoding UTF8)
        $note = Get-AnonymizationNote
        $parts = $aiText -split "`r?`n", 2
        if ($parts.Count -eq 2) {
            $aiText = $parts[0] + "`r`n" + $note + "`r`n" + $parts[1]
        } else {
            $aiText = $note + "`r`n" + $aiText
        }
        Set-Content -LiteralPath $aiPath -Value $aiText -Encoding UTF8
        $aiAnonymized = $true
        Write-Log ("AI log anonymized: {0} pseudonyms created" -f @($script:AnonMap.Keys).Count) 'OK'
    } else {
        Copy-Item -LiteralPath $reportPath -Destination $aiPath -Force
    }

    if ($transcriptStarted) {
        try { Stop-Transcript | Out-Null } catch { }
        $transcriptStarted = $false
    }

    $zipPath = $null
    if ($Zip) {
        Write-Log 'Creating ZIP archive ...' 'INFO'
        # Bei -Anonymize auch den Dateinamen neutral halten (sonst steht der
        # Klarmen-Hostname im Dateinamen des KI-Archivs)
        $zipName = if ($Anonymize) { ("LuxLens_AI-Data_{0}.zip" -f $stamp) } else { ("{0}_{1}.zip" -f $env:COMPUTERNAME, $stamp) }
        $zipPath = Join-Path $OutputPath $zipName
        try {
            # ZIP schlank halten (Rohdaten > 2 MB weglassen); bei -Anonymize alle
            # Textinhalte vor dem Packen pseudonymisieren (DSGVO)
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $zipObj = [System.IO.Compression.ZipFile]::Open($zipPath, 'Create')
            $stage = $null
            if ($Anonymize) {
                if (-not $script:AnonMap) { $null = New-Anonymizer }
                $stage = Join-Path $env:TEMP ("LuxLensZip_" + [guid]::NewGuid().ToString('N'))
                New-Item -ItemType Directory -Path $stage -Force | Out-Null
            }
            Get-ChildItem -Path $outDir -Recurse -File | Where-Object { $_.Length -lt 2MB } | ForEach-Object {
                $rel = $_.FullName.Substring($outDir.Length).TrimStart('\', '/')
                if ($stage) {
                    $rel = Protect-PrivacyText -Text $rel
                    $dst = Join-Path $stage $rel
                    Protect-PrivacyFile -SourcePath $_.FullName -DestinationPath $dst
                    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zipObj, $dst, $rel) | Out-Null
                } else {
                    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zipObj, $_.FullName, $rel) | Out-Null
                }
            }
            $zipObj.Dispose()
            if ($stage) { Remove-Item -Recurse -Force $stage -ErrorAction SilentlyContinue }
            Write-Log ("ZIP created: {0}" -f $zipPath) 'OK'
        } catch {
            Write-Log ("ZIP creation failed: {0}" -f $_.Exception.Message) 'WARN'
            $zipPath = $null
        }
    }

    $dur = (Get-Date) - $script:StartTime
    Write-Log ("Analysis completed in {0} seconds. Findings: {1}" -f [math]::Round($dur.TotalSeconds, 0), @($script:Findings).Count) 'OK'
    Write-ConsoleSummary -ReportPath $reportPath -JsonPath $jsonPath

    # Ergebnis-Zusammenfassung fuer die GUI
    if ($ResultPath) {
        $bySev = @{}
        foreach ($f in @($script:Findings)) { $bySev[$f.Severity] = 1 + $bySev[$f.Severity] }
        $result = [pscustomobject]@{
            Success       = $true
            AiAnonymized  = [bool]$aiAnonymized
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
