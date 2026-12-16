
# ============================================================================
#  Einstiegspunkt
# ============================================================================
# Checking requirement: .NET Framework 4.8 (enforced without external config file)
if (-not (Test-DotNet48)) {
    $netMsg = 'LuxLens requires Microsoft .NET Framework 4.8 (or newer).'
    if ($Cli) {
        Write-Host $netMsg -ForegroundColor Red
        Write-Host 'Please install: https://dotnet.microsoft.com/download/dotnet-framework/net48' -ForegroundColor Red
    } else {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [System.Windows.Forms.MessageBox]::Show(
                ($netMsg + "`n`nPlease install .NET Framework 4.8 and start LuxLens again."),
                'LuxLens', 'OK', 'Error') | Out-Null
        } catch { }
    }
    exit 1
}

if ($ScopeCsv) {
    # Areas as a single string (e.g. "System|AD") - quote-safe for child processes
    $Scope = @($ScopeCsv -split '\|')
}

# Self detection: is the app running as an EXE (ps2exe) or as a script?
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
            Deep      = $Deep
            Anonymize = $Anonymize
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
    # In the EXE (ps2exe, -noConsole) EVERY host output (Write-Host, errors,
    # warnings) would open a modal message box. Therefore all console and
    # error streams are swallowed - results are in report/JSON/live log.
    $ErrorActionPreference = 'SilentlyContinue'
    & $dispatch 2>$null 3>$null 4>$null 5>$null 6>$null
} else {
    & $dispatch
}
