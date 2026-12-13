# Screenshots aller vier Tabs der EXE (PrintWindow + TCM_SETCURFOCUS zum Umschalten)
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class Win32Shot3 {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern bool EnumChildWindows(IntPtr hWndParent, EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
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

# TabControl-Fenster suchen
$script:tabWnd = [IntPtr]::Zero
$enum = {
    param($hh, $l)
    $sb = New-Object System.Text.StringBuilder 128
    [void][Win32Shot3]::GetClassName($hh, $sb, 128)
    if ($sb.ToString() -like '*SysTabControl32*') { $script:tabWnd = $hh }
    return $true
}
[void][Win32Shot3]::EnumChildWindows($h, $enum, [IntPtr]::Zero)
Write-Host ("TabControl: {0}" -f $script:tabWnd)

function Shot($name) {
    $rect = New-Object Win32Shot3+RECT
    [void][Win32Shot3]::GetWindowRect($h, [ref]$rect)
    $w = $rect.Right - $rect.Left; $ht = $rect.Bottom - $rect.Top
    $bmp = New-Object System.Drawing.Bitmap($w, $ht)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $hdc = $g.GetHdc()
    [void][Win32Shot3]::PrintWindow($h, $hdc, 2)
    $g.ReleaseHdc($hdc)
    $file = Join-Path $PSScriptRoot ("wa2_{0}.png" -f $name)
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host ("Screenshot: {0}" -f $file)
}

# TCM_SETCURFOCUS (0x1330) schaltet den Reiter
function Select-Tab([int]$index) {
    [void][Win32Shot3]::SendMessage($script:tabWnd, 0x1330, [IntPtr]$index, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 700
}

Select-Tab 0; Shot 'tab1_analyse'
Select-Tab 1; Shot 'tab2_reparatur'
Select-Tab 2; Shot 'tab3_performance'
Select-Tab 3; Shot 'tab4_berichte'

Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
