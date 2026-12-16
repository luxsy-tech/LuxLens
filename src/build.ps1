# ============================================================================
#  LuxLens - Build: fasst die Quellbausteine (src\) zu LuxLens.ps1 zusammen
# ============================================================================
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path (Join-Path $PSScriptRoot 'Core.ps1'))) { $root = $PSScriptRoot }

$parts = @(
    '_header.ps1',
    'Core.ps1',
    'Checks.System.ps1',
    'Checks.EventLog.ps1',
    'Checks.ActiveDirectory.ps1',
    'Checks.RdpRds.ps1',
    'Checks.SqlServer.ps1',
    'Checks.SapBusinessOne.ps1',
    'Checks.Network.ps1',
    'Checks.Storage.ps1',
    'Checks.Security.ps1',
    'Checks.TasksServices.ps1',
    'Runner.ps1',
    'Anonymize.ps1',
    'Performance.ps1',
    'Checks.PerfDiag.ps1',
    'Checks.DeepSystem.ps1',
    'Checks.DeepNetwork.ps1',
    'Checks.DeepStorage.ps1',
    'Checks.DeepApplications.ps1',
    'Checks.DeepDirectory.ps1',
    'Gui.ps1',
    '_footer.ps1'
)

$srcDir = Join-Path $root 'src'
if (-not (Test-Path (Join-Path $srcDir 'Core.ps1'))) { $srcDir = $PSScriptRoot }
$outFile = Join-Path (Split-Path -Parent $srcDir) 'LuxLens.ps1'
if ((Split-Path -Leaf $srcDir) -ne 'src') { $outFile = Join-Path $PSScriptRoot '..\LuxLens.ps1' }

$sb = New-Object System.Text.StringBuilder
foreach ($p in $parts) {
    $path = Join-Path $srcDir $p
    if (-not (Test-Path -LiteralPath $path)) { throw ("Quelldatei fehlt: {0}" -f $path) }
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('# ============================================================================')
    [void]$sb.AppendLine(('#  BAUSTEIN: {0}' -f $p))
    [void]$sb.AppendLine('# ============================================================================')
    [void]$sb.Append((Get-Content -Raw -Encoding UTF8 $path))
}

[IO.File]::WriteAllText($outFile, $sb.ToString(), (New-Object System.Text.UTF8Encoding $true))
Write-Host ("Erstellt: {0} ({1:N0} KB)" -f $outFile, ((Get-Item $outFile).Length / 1KB))

# Syntaxpruefung
$errors = $null
$tokens = $null
[System.Management.Automation.Language.Parser]::ParseFile($outFile, [ref]$tokens, [ref]$errors) | Out-Null
if ($errors.Count -gt 0) {
    Write-Host 'SYNTAXFEHLER:' -ForegroundColor Red
    $errors | Select-Object -First 20 | ForEach-Object {
        Write-Host ("  Zeile {0}: {1}" -f $_.Extent.StartLineNumber, $_.Message) -ForegroundColor Yellow
    }
    exit 1
}
Write-Host 'Syntax OK' -ForegroundColor Green
