# Misst die UI-Thread-Latenz mit aktivem Live-Monitor (Performance-Reiter)
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class Win32Latency {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern bool EnumChildWindows(IntPtr hWndParent, EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdcBlt, uint nFlags);
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
}
"@

$proc = Start-Process -FilePath 'C:\Users\Administrator\Desktop\WinLogs\LuxLens.exe' -PassThru
Start-Sleep -Seconds 12
$proc.Refresh()
$h = $proc.MainWindowHandle
if (-not $h) { Write-Host 'kein Fenster'; exit 1 }

# Tab "Performance" (Index 2) oeffnen -> Sampler startet
$script:tab = [IntPtr]::Zero
$e = {
    param($hh, $l)
    $cb = New-Object System.Text.StringBuilder 64
    [void][Win32Latency]::GetClassName($hh, $cb, 64)
    if ($cb.ToString() -like '*SysTabControl32*') { $script:tab = $hh }
    return $true
}
[void][Win32Latency]::EnumChildWindows($h, $e, [IntPtr]::Zero)
[void][Win32Latency]::SendMessage($script:tab, 0x1330, [IntPtr]2, [IntPtr]::Zero)
Write-Host 'Performance-Reiter geoeffnet - Monitor laeuft ...'
Start-Sleep -Seconds 10

# UI-Latenz: WM_GETTEXT muss synchron vom UI-Thread beantwortet werden
$results = @()
for ($i = 0; $i -lt 5; $i++) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $sb = New-Object System.Text.StringBuilder 512
    $buf = [System.Runtime.InteropServices.Marshal]::StringToHGlobalAuto('                                                  ')
    [void][Win32Latency]::SendMessage($h, 0x000D, [IntPtr]512, $buf)
    $sw.Stop()
    $results += $sw.ElapsedMilliseconds
    Start-Sleep -Milliseconds 300
}
Write-Host ("UI-Antwortzeiten (ms): {0}  -> Durchschnitt: {1} ms" -f ($results -join ', '), [math]::Round(($results | Measure-Object -Average).Average, 1))

# Screenshot: zeigt die gefuellten Monitor-Balken
$rect = New-Object Win32Latency+RECT
[void][Win32Latency]::GetWindowRect($h, [ref]$rect)
$w = $rect.Right - $rect.Left; $ht = $rect.Bottom - $rect.Top
$bmp = New-Object System.Drawing.Bitmap($w, $ht)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$hdc = $g.GetHdc()
[void][Win32Latency]::PrintWindow($h, $hdc, 2)
$g.ReleaseHdc($hdc)
$bmp.Save('C:\Users\Administrator\Desktop\WinLogs\src\wa2_monitor.png', [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Write-Host 'Screenshot: wa2_monitor.png'
Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
