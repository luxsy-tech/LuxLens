
# ============================================================================
#  Einstiegspunkt
# ============================================================================
# Voraussetzung pruefen: .NET Framework 4.8 (ohne externe Config-Datei erzwungen)
if (-not (Test-DotNet48)) {
    $netMsg = 'LuxLens benoetigt Microsoft .NET Framework 4.8 (oder neuer).'
    if ($Cli) {
        Write-Host $netMsg -ForegroundColor Red
        Write-Host 'Bitte installieren: https://dotnet.microsoft.com/download/dotnet-framework/net48' -ForegroundColor Red
    } else {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [System.Windows.Forms.MessageBox]::Show(
                ($netMsg + "`n`nBitte installieren Sie .NET Framework 4.8 und starten Sie LuxLens erneut."),
                'LuxLens', 'OK', 'Error') | Out-Null
        } catch { }
    }
    exit 1
}

if ($ScopeCsv) {
    # Bereiche als Einzelstring (z.B. "System|AD") - anfuehrungsfehler-sicher fuer Kindprozesse
    $Scope = @($ScopeCsv -split '\|')
}

# Selbst-Erkennung: laeuft die App als EXE (ps2exe) oder als Skript?
$selfPath = $null
$selfMode = 'Script'
try {
    $exe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if ($exe -and ($exe -notmatch '(?i)\\(powershell|pwsh)(\.exe)?$')) {
        $selfMode = 'Exe'
        $selfPath = $exe
    }
} catch { }
if (-not $selfPath) { $selfPath = $PSCommandPath }

$dispatch = {
    if ($Cli) {
        $runParams = @{
            Scope     = $Scope
            EventDays = $EventDays
            LogDays   = $LogDays
            Quick     = $Quick
            Zip       = $Zip
            NoOpen    = $NoOpen
        }
        if ($OutputPath)    { $runParams.OutputPath = $OutputPath }
        if ($LiveLogPath)   { $runParams.LiveLogPath = $LiveLogPath }
        if ($LiveJsonlPath) { $runParams.LiveJsonlPath = $LiveJsonlPath }
        if ($ResultPath)    { $runParams.ResultPath = $ResultPath }
        Start-LuxLensAnalysis @runParams
    } else {
        Show-LuxLensGui -SelfPath $selfPath -SelfMode $selfMode
    }
}

if ($selfMode -eq 'Exe') {
    # In der EXE (ps2exe, -noConsole) wuerde JEDE Host-Ausgabe (Write-Host, Fehler,
    # Warnungen) ein modales MessageBox oeffnen. Deshalb werden alle Konsolen-
    # und Fehlerstroeme verschluckt - die Ergebnisse stehen in Bericht/JSON/Live-Log.
    $ErrorActionPreference = 'SilentlyContinue'
    & $dispatch 2>$null 3>$null 4>$null 5>$null 6>$null
} else {
    & $dispatch
}
