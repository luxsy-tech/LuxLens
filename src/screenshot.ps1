# ============================================================================
#  LuxLens - Screenshot des Hauptfensters (zur Layoutpruefung)
# ============================================================================
param([string]$Target = (Join-Path (Split-Path -Parent $PSScriptRoot) 'LuxLens.ps1'),
      [string]$OutFile = (Join-Path $env:TEMP 'LuxLens_shot.png'))

$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Win32Rect {
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
}
"@

if ($Target -like '*.exe') { $proc = Start-Process -FilePath $Target -PassThru }
else { $proc = Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $Target) -PassThru }
Start-Sleep -Seconds 12
$proc.Refresh()
if (-not $proc.MainWindowHandle) { Start-Sleep -Seconds 5; $proc.Refresh() }
$h = $proc.MainWindowHandle
if (-not $h) { Write-Host 'kein Fenster'; Stop-Process -Id $proc.Id -Force; exit 1 }

[void][Win32Rect]::SetForegroundWindow($h)
Start-Sleep -Seconds 1
$rect = New-Object Win32Rect+RECT
[void][Win32Rect]::GetWindowRect($h, [ref]$rect)
$w = $rect.Right - $rect.Left
$ht = $rect.Bottom - $rect.Top
Write-Host ("Fenster: {0}x{1} an ({2},{3})" -f $w, $ht, $rect.Left, $rect.Top)

$bmp = New-Object System.Drawing.Bitmap($w, $ht)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($rect.Left, $rect.Top, 0, 0, (New-Object System.Drawing.Size($w, $ht)))
$bmp.Save($OutFile, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
Write-Host ("Screenshot: {0}" -f $OutFile)
