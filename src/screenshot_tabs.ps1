# ============================================================================
#  LuxLens - Screenshots aller Tabs (zur Layoutpruefung)
#  Reiter werden per Mausklick umgeschaltet (Positionen relativ zum Fenster)
# ============================================================================
param([string]$Target = (Join-Path (Split-Path -Parent $PSScriptRoot) 'LuxLens.ps1'),
      [string]$OutDir = $env:TEMP)

$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Win32Shot {
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")]
    public static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")]
    public static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, IntPtr dwExtraInfo);
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
}
"@

function Click([int]$x, [int]$y) {
    [void][Win32Shot]::SetCursorPos($x, $y)
    Start-Sleep -Milliseconds 200
    [Win32Shot]::mouse_event(0x0002, 0, 0, 0, [IntPtr]::Zero)   # LEFTDOWN
    [Win32Shot]::mouse_event(0x0004, 0, 0, 0, [IntPtr]::Zero)   # LEFTUP
    Start-Sleep -Milliseconds 400
}

if ($Target -like '*.exe') { $proc = Start-Process -FilePath $Target -PassThru }
else { $proc = Start-Process powershell.exe -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',('"{0}"' -f $Target) -PassThru }
Start-Sleep -Seconds 12
$proc.Refresh()
$h = $proc.MainWindowHandle
if (-not $h) { Start-Sleep -Seconds 5; $proc.Refresh(); $h = $proc.MainWindowHandle }
if (-not $h) { Write-Host 'kein Fenster'; Stop-Process -Id $proc.Id -Force; exit 1 }

function Shot($name) {
    [void][Win32Shot]::SetForegroundWindow($h)
    Start-Sleep -Milliseconds 700
    $rect = New-Object Win32Shot+RECT
    [void][Win32Shot]::GetWindowRect($h, [ref]$rect)
    $w = $rect.Right - $rect.Left; $ht = $rect.Bottom - $rect.Top
    $bmp = New-Object System.Drawing.Bitmap($w, $ht)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($rect.Left, $rect.Top, 0, 0, (New-Object System.Drawing.Size($w, $ht)))
    $file = Join-Path $OutDir ("wa_{0}.png" -f $name)
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host ("Screenshot: {0}" -f $file)
}

$rect = New-Object Win32Shot+RECT
[void][Win32Shot]::GetWindowRect($h, [ref]$rect)

# Reiter-Mittelpunkte in Fensterkoordinaten (y = Titelleiste + Header + Reiterleiste)
$tabY = $rect.Top + 115
Shot 'tab1_analyse'

Click ($rect.Left + 205) $tabY
Shot 'tab2_reparatur'

Click ($rect.Left + 370) $tabY
Shot 'tab3_berichte'

Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
