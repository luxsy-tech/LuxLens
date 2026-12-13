# Prueft die Aufklappliste des "Anzeige:"-Auswahlfeldes
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class Win32T6 {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern bool EnumChildWindows(IntPtr hWndParent, EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")]
    public static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")]
    public static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, IntPtr dwExtraInfo);
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
}
"@

$proc = Start-Process -FilePath 'C:\Users\Administrator\Desktop\WinLogs\LuxLens.exe' -PassThru
Start-Sleep -Seconds 12
$proc.Refresh()
$h = $proc.MainWindowHandle
if (-not $h) { Write-Host 'kein Fenster'; exit 1 }

# ComboBox per Klasse finden
$script:cmb = [IntPtr]::Zero
$e = {
    param($hh, $l)
    $cb = New-Object System.Text.StringBuilder 128
    [void][Win32T6]::GetClassName($hh, $cb, 128)
    if ($cb.ToString() -like 'WindowsForms10.COMBOBOX*') { $script:cmb = $hh }
    return $true
}
[void][Win32T6]::EnumChildWindows($h, $e, [IntPtr]::Zero)
Write-Host ("ComboBox: {0}" -f $script:cmb)
if ($script:cmb -eq [IntPtr]::Zero) { Stop-Process -Id $proc.Id -Force; exit 1 }

$rect = New-Object Win32T6+RECT
[void][Win32T6]::GetWindowRect($script:cmb, [ref]$rect)
[void][Win32T6]::SetForegroundWindow($h)
Start-Sleep -Milliseconds 600
# Aufklappliste per Nachricht oeffnen (CB_SHOWDROPDOWN = 0x014F)
[void][Win32T6]::SendMessage($script:cmb, 0x014F, [IntPtr]1, [IntPtr]::Zero)
Start-Sleep -Seconds 2

# Fensterbereich vom Bildschirm holen (Aufklappliste ist ein eigenes Popup)
$mrect = New-Object Win32T6+RECT
[void][Win32T6]::GetWindowRect($h, [ref]$mrect)
$w = $mrect.Right - $mrect.Left; $ht = $mrect.Bottom - $mrect.Top
$bmp = New-Object System.Drawing.Bitmap($w, $ht)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($mrect.Left, $mrect.Top, 0, 0, (New-Object System.Drawing.Size($w, $ht)))
$out = Join-Path $PSScriptRoot 'check_combobox.png'
$bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Write-Host ("Screenshot: {0}" -f $out)
Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
