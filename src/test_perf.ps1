# Testet die Performance-Funktionen inkl. Backup/Wiederherstellung
$ErrorActionPreference = 'Continue'
. .\src\Core.ps1
. .\src\Performance.ps1

$backupRoot = Join-Path $env:TEMP 'WAPerfTest'
Remove-Item -Recurse -Force $backupRoot -ErrorAction SilentlyContinue

Write-Host '=== 1) Backup erstellen ==='
$dir = New-PerformanceBackup -BackupRoot $backupRoot -Reason 'Test'
Write-Host ("Backup-Ordner: {0}" -f $dir)
Get-ChildItem $dir | Select-Object Name, Length | Format-Table -AutoSize

Write-Host '=== 2) Zustand VOR der Aenderung ==='
$before = Get-PerformanceState
Write-Host ("Visuelle Effekte: {0}" -f $before['Visuelle Effekte'])
Write-Host ("Prozessorplanung: {0}" -f $before['Prozessorplanung'])

Write-Host ''
Write-Host '=== 3) Einstellung aendern (Visuelle Effekte -> Optik) ==='
Invoke-PerformanceAction -Key 'VisualFx' -Value 'Appearance' | Out-Host
$changed = Get-PerformanceState
Write-Host ("Visuelle Effekte jetzt: {0}" -f $changed['Visuelle Effekte'])

Write-Host ''
Write-Host '=== 4) Backup wiederherstellen ==='
$log = Restore-PerformanceBackup -BackupDir $dir
Write-Host $log

Write-Host ''
Write-Host '=== 5) Zustand NACH der Wiederherstellung ==='
$after = Get-PerformanceState
Write-Host ("Visuelle Effekte: {0}" -f $after['Visuelle Effekte'])
Write-Host ("Prozessorplanung: {0}" -f $after['Prozessorplanung'])

if ($after['Visuelle Effekte'] -eq $before['Visuelle Effekte']) {
    Write-Host 'BACKUP-TEST BESTANDEN: Zustand wurde wiederhergestellt.' -ForegroundColor Green
} else {
    Write-Host 'BACKUP-TEST FEHLGESCHLAGEN' -ForegroundColor Red
}
Remove-Item -Recurse -Force $backupRoot -ErrorAction SilentlyContinue
