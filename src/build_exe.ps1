# ============================================================================
#  LuxLens - build_exe.ps1
#  Kompletter EXE-Build als EINZELDATEI:
#   - Quelle zusammenfassen
#   - kompilieren mit eingebettetem Manifest (DPI PerMonitorV2, Admin, Kompatibilitaet)
#   - OHNE externe Config-Datei (4.8-Forderung ist als Startpruefung im Programm)
#   - automatische Verifikation
#  Aufruf: powershell -ExecutionPolicy Bypass -File src\build_exe.ps1
# ============================================================================
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root 'LuxLens.exe'

Write-Host '[1/4] Quelle zusammenfassen ...'
& (Join-Path $PSScriptRoot 'build.ps1')

Write-Host '[2/4] EXE kompilieren (ps2exe, Manifest eingebettet, ohne Config) ...'
Import-Module ps2exe
Invoke-ps2exe `
    -inputFile  (Join-Path $root 'LuxLens.ps1') `
    -outputFile $exe `
    -noConsole -STA -noConfigFile `
    -DPIAware -requireAdmin -supportOS -longPaths `
    -iconFile (Join-Path $PSScriptRoot 'luxlens.ico') `
    -title 'LuxLens' `
    -description 'Windows Diagnose & Reparatur' `
    -product 'LuxLens' `
    -company 'LuxLens' `
    -version '1.0.0.0' `
    -copyright 'LuxLens 1.0' `
    -Verbose:$false | Out-Null

Write-Host '[3/4] Nebenprodukte entfernen (Config/Manifest-Dateien) ...'
Remove-Item -Force ($exe + '.config'), ($exe + '.win32manifest'), (Join-Path $root 'LuxLens.ps1') -ErrorAction SilentlyContinue

Write-Host '[4/4] Verifikation ...'
if (Test-Path ($exe + '.config')) { Write-Host 'FEHLER: Config-Datei vorhanden' -ForegroundColor Red; exit 1 }
if (-not (Test-Path $exe)) { Write-Host 'FEHLER: EXE fehlt' -ForegroundColor Red; exit 1 }
$vi = (Get-Item $exe).VersionInfo
Write-Host ("OK: LuxLens.exe v{0} als Einzeldatei ({1:N0} Bytes, ohne .config)" -f $vi.FileVersion, (Get-Item $exe).Length) -ForegroundColor Green

# Manifest-Pruefung: DPI + Admin eingebettet?
$bytes = [IO.File]::ReadAllBytes($exe)
$text = [System.Text.Encoding]::ASCII.GetString($bytes)
if ($text -match 'PerMonitorV2' -and $text -match 'requireAdministrator') {
    Write-Host 'OK: Manifest eingebettet (DPI PerMonitorV2 + Administratoranforderung)' -ForegroundColor Green
} else {
    Write-Host 'WARNUNG: Manifest-Inhalt nicht eindeutig gefunden' -ForegroundColor Yellow
}
