# ============================================================================
#  LuxLens - GUI-Test: startet die App, klickt "Analyse starten" (BM_CLICK)
#  und prueft, ob Live-Daten + Ergebnis entstehen.
#  Aufruf: .\test_gui.ps1 [-Target <Pfad zur App>]
# ============================================================================
param([string]$Target = (Join-Path (Split-Path -Parent $PSScriptRoot) 'LuxLens.ps1'))

$ErrorActionPreference = 'Continue'
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class Win32Click {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern bool EnumChildWindows(IntPtr hWndParent, EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
}
"@

Write-Host ("Testziel: {0}" -f $Target)
if ($Target -like '*.exe') {
    $proc = Start-Process -FilePath $Target -PassThru
} else {
    $proc = Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $Target) -PassThru
}
Start-Sleep -Seconds 12
$proc.Refresh()
if ($proc.HasExited) { Write-Host "FEHLER: App sofort beendet (Exitcode $($proc.ExitCode))" -ForegroundColor Red; exit 1 }
$mainWnd = $proc.MainWindowHandle
if (-not $mainWnd) { Start-Sleep -Seconds 5; $proc.Refresh(); $mainWnd = $proc.MainWindowHandle }
if (-not $mainWnd) { Write-Host 'FEHLER: kein Hauptfenster' -ForegroundColor Red; Stop-Process -Id $proc.Id -Force; exit 1 }
Write-Host ("Fenster: '{0}'" -f $proc.MainWindowTitle)

$script:found = @{}
$enum = {
    param($h, $l)
    $sb = New-Object System.Text.StringBuilder 256
    [void][Win32Click]::GetWindowText($h, $sb, 256)
    $txt = $sb.ToString()
    if ($txt -in @('Analyse starten', 'Schnellmodus (weniger tief)')) { $script:found[$txt] = $h }
    return $true
}
[void][Win32Click]::EnumChildWindows($mainWnd, $enum, [IntPtr]::Zero)
foreach ($k in $script:found.Keys) { Write-Host ("Control: '{0}'" -f $k) }

if ($script:found.ContainsKey('Schnellmodus (weniger tief)')) {
    [void][Win32Click]::SendMessage($script:found['Schnellmodus (weniger tief)'], 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 400
}
if (-not $script:found.ContainsKey('Analyse starten')) { Write-Host 'FEHLER: Start-Button nicht gefunden' -ForegroundColor Red; Stop-Process -Id $proc.Id -Force; exit 1 }
[void][Win32Click]::SendMessage($script:found['Analyse starten'], 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero)
Write-Host 'Analyse gestartet - warte auf Live-Daten ...'

$verified = $false
for ($i = 0; $i -lt 100; $i++) {
    Start-Sleep -Seconds 3
    $dirs = Get-ChildItem $env:TEMP -Directory -Filter 'LuxLensRun_*' | Sort-Object LastWriteTime -Descending
    if ($dirs.Count -gt 0) {
        $runDir = $dirs[0].FullName
        $logLines = 0; $findings = 0; $hasResult = $false
        if (Test-Path (Join-Path $runDir 'progress.log')) { $logLines = (Get-Content (Join-Path $runDir 'progress.log') -ErrorAction SilentlyContinue).Count }
        if (Test-Path (Join-Path $runDir 'findings.jsonl')) { $findings = (Get-Content (Join-Path $runDir 'findings.jsonl') -ErrorAction SilentlyContinue).Count }
        if (Test-Path (Join-Path $runDir 'result.json')) { $hasResult = $true }
        if ($i % 5 -eq 0 -or $hasResult) { Write-Host ("  [{0}s] Logzeilen: {1} | Befunde: {2} | Ergebnis: {3}" -f ($i * 3), $logLines, $findings, $hasResult) }
        if ($hasResult) {
            $r = Get-Content (Join-Path $runDir 'result.json') -Raw | ConvertFrom-Json
            Write-Host ("Ergebnis: Erfolg={0} | Befunde={1} | Bericht vorhanden={2}" -f $r.Success, $r.Findings.Count, (Test-Path $r.ReportPath)) -ForegroundColor Green
            $verified = $true
            break
        }
    }
}
if ($verified) { Write-Host 'GUI-TEST BESTANDEN' -ForegroundColor Green } else { Write-Host 'GUI-TEST FEHLGESCHLAGEN' -ForegroundColor Yellow }
Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
