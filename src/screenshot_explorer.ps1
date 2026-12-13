# Screenshot eines Explorer-Fensters (Icon-Darstellung der EXE pruefen)
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class Win32Exp {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")]
    public static extern bool EnumWindows(EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdcBlt, uint nFlags);
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
}
"@

Start-Process explorer.exe -ArgumentList 'C:\Users\Administrator\Desktop\WinLogs'
Start-Sleep -Seconds 5

$script:explorerWnd = [IntPtr]::Zero
$enum = {
    param($h, $l)
    $sb = New-Object System.Text.StringBuilder 256
    [void][Win32Exp]::GetWindowText($h, $sb, 256)
    $cb = New-Object System.Text.StringBuilder 128
    [void][Win32Exp]::GetClassName($h, $cb, 128)
    if ($cb.ToString() -eq 'CabinetWClass' -and $sb.ToString() -like '*WinLogs*') { $script:explorerWnd = $h }
    return $true
}
[void][Win32Exp]::EnumWindows($enum, [IntPtr]::Zero)
if ($script:explorerWnd -eq [IntPtr]::Zero) { Write-Host 'Explorer-Fenster nicht gefunden'; exit 1 }

[void][Win32Exp]::ShowWindow($script:explorerWnd, 3)   # maximieren
Start-Sleep -Seconds 2

$rect = New-Object Win32Exp+RECT
[void][Win32Exp]::GetWindowRect($script:explorerWnd, [ref]$rect)
$w = $rect.Right - $rect.Left; $ht = $rect.Bottom - $rect.Top
$bmp = New-Object System.Drawing.Bitmap($w, $ht)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$hdc = $g.GetHdc()
[void][Win32Exp]::PrintWindow($script:explorerWnd, $hdc, 2)
$g.ReleaseHdc($hdc)
$out = 'C:\Users\Administrator\Desktop\WinLogs\src\explorer_check.png'
$bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Write-Host ("Screenshot: {0}" -f $out)
