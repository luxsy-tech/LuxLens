# Screenshot der EXE-GUI mit gefuellter Ergebnisliste (Analyse laeuft)
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class Win32Final {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern bool EnumChildWindows(IntPtr hWndParent, EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdcBlt, uint nFlags);
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
}
"@

$proc = Start-Process -FilePath 'C:\Users\Administrator\Desktop\WinLogs\LuxLens.exe' -PassThru
Start-Sleep -Seconds 12
$proc.Refresh()
$h = $proc.MainWindowHandle
if (-not $h) { Write-Host 'kein Fenster'; Stop-Process -Id $proc.Id -Force; exit 1 }

$script:btn = $null
$enum = {
    param($hh, $l)
    $sb = New-Object System.Text.StringBuilder 128
    [void][Win32Final]::GetWindowText($hh, $sb, 128)
    if ($sb.ToString() -eq 'Analyse starten') { $script:btn = $hh }
    return $true
}
[void][Win32Final]::EnumChildWindows($h, $enum, [IntPtr]::Zero)
if ($script:btn) { [void][Win32Final]::SendMessage($script:btn, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero) }

# warten bis Befunde in der Liste stehen
Start-Sleep -Seconds 75

# Fensterinhalt direkt erfassen (funktioniert auch im Hintergrund)
$rect = New-Object Win32Final+RECT
[void][Win32Final]::GetWindowRect($h, [ref]$rect)
$w = $rect.Right - $rect.Left; $ht = $rect.Bottom - $rect.Top
$bmp = New-Object System.Drawing.Bitmap($w, $ht)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$hdc = $g.GetHdc()
[void][Win32Final]::PrintWindow($h, $hdc, 2)
$g.ReleaseHdc($hdc)
$out = 'C:\Users\Administrator\Desktop\WinLogs\src\shot_final.png'
$bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Write-Host ("Screenshot: {0}" -f $out)
Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
