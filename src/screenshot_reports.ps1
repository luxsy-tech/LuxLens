# Testet: Analyse -> Berichte-Reiter (Dateiliste) + Aufklappliste "Anzeige:"
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Text;
using System.Runtime.InteropServices;
public class Win32T5 {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern bool EnumChildWindows(IntPtr hWndParent, EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern bool EnumWindows(EnumProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdcBlt, uint nFlags);
    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")]
    public static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")]
    public static extern void mouse_event(uint dwFlags, uint dx, uint dy, uint dwData, IntPtr dwExtraInfo);
    public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
}
"@

function Find-ChildByText($parent, $text) {
    $script:found = [IntPtr]::Zero
    $e = {
        param($h, $l)
        $sb = New-Object System.Text.StringBuilder 128
        [void][Win32T5]::GetWindowText($h, $sb, 128)
        if ($sb.ToString() -eq $text) { $script:found = $h }
        return $true
    }
    [void][Win32T5]::EnumChildWindows($parent, $e, [IntPtr]::Zero)
    return $script:found
}

function Shot($h, $name) {
    $rect = New-Object Win32T5+RECT
    [void][Win32T5]::GetWindowRect($h, [ref]$rect)
    $w = $rect.Right - $rect.Left; $ht = $rect.Bottom - $rect.Top
    $bmp = New-Object System.Drawing.Bitmap($w, $ht)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $hdc = $g.GetHdc()
    [void][Win32T5]::PrintWindow($h, $hdc, 2)
    $g.ReleaseHdc($hdc)
    $file = Join-Path $PSScriptRoot ("check_{0}.png" -f $name)
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host ("Screenshot: {0}" -f $file)
}

$proc = Start-Process -FilePath 'C:\Users\Administrator\Desktop\WinLogs\LuxLens.exe' -PassThru
Start-Sleep -Seconds 12
$proc.Refresh()
$h = $proc.MainWindowHandle
if (-not $h) { Write-Host 'kein Fenster'; exit 1 }

# Schnellmodus + Analyse starten
foreach ($btnName in @('Schnellmodus (weniger tief)', 'Analyse starten')) {
    $b = Find-ChildByText $h $btnName
    if ($b -ne [IntPtr]::Zero) { [void][Win32T5]::SendMessage($b, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero); Write-Host ("geklickt: {0}" -f $btnName) }
    Start-Sleep -Milliseconds 400
}

# auf Ergebnis warten
$done = $false
for ($i = 0; $i -lt 80; $i++) {
    Start-Sleep -Seconds 3
    $dirs = Get-ChildItem $env:TEMP -Directory -Filter 'LuxLensRun_*' | Sort-Object LastWriteTime -Descending
    if ($dirs.Count -gt 0 -and (Test-Path (Join-Path $dirs[0].FullName 'result.json'))) { $done = $true; break }
}
Write-Host ("Analyse fertig: {0}" -f $done)

# Abschluss-Dialog schliessen
Start-Sleep -Seconds 2
$script:dlg = [IntPtr]::Zero
$de = {
    param($hh, $l)
    $cb = New-Object System.Text.StringBuilder 64
    [void][Win32T5]::GetClassName($hh, $cb, 64)
    if ($cb.ToString() -eq '#32770') { $script:dlg = $hh }
    return $true
}
[void][Win32T5]::EnumWindows($de, [IntPtr]::Zero)
if ($script:dlg -ne [IntPtr]::Zero) {
    $ok = Find-ChildByText $script:dlg 'OK'
    if ($ok -ne [IntPtr]::Zero) { [void][Win32T5]::SendMessage($ok, 0x00F5, [IntPtr]::Zero, [IntPtr]::Zero); Write-Host 'Dialog geschlossen' }
}
Start-Sleep -Seconds 1

# Tab 4 (Berichte & Rohdaten)
$tabWnd = Find-ChildByText $h ''
# TabControl per Klasse suchen
$script:tab = [IntPtr]::Zero
$te = {
    param($hh, $l)
    $cb = New-Object System.Text.StringBuilder 64
    [void][Win32T5]::GetClassName($hh, $cb, 64)
    if ($cb.ToString() -like '*SysTabControl32*') { $script:tab = $hh }
    return $true
}
[void][Win32T5]::EnumChildWindows($h, $te, [IntPtr]::Zero)
[void][Win32T5]::SendMessage($script:tab, 0x1330, [IntPtr]3, [IntPtr]::Zero)
Start-Sleep -Seconds 1
Shot $h 'tab4_berichte'

# Zurueck zu Analyse, ComboBox oeffnen (Aufklappliste)
[void][Win32T5]::SendMessage($script:tab, 0x1330, [IntPtr]0, [IntPtr]::Zero)
Start-Sleep -Seconds 1
$cmb = Find-ChildByText $h 'Alle Befunde'
if ($cmb -ne [IntPtr]::Zero) {
    $rect = New-Object Win32T5+RECT
    [void][Win32T5]::GetWindowRect($cmb, [ref]$rect)
    [void][Win32T5]::SetForegroundWindow($h)
    Start-Sleep -Milliseconds 500
    $cx = [int](($rect.Left + $rect.Right) / 2); $cy = [int](($rect.Top + $rect.Bottom) / 2)
    [void][Win32T5]::SetCursorPos($cx, $cy)
    Start-Sleep -Milliseconds 200
    [Win32T5]::mouse_event(0x0002, 0, 0, 0, [IntPtr]::Zero)
    [Win32T5]::mouse_event(0x0004, 0, 0, 0, [IntPtr]::Zero)
    Start-Sleep -Seconds 1
    # Screenshot des Bildschirms (Aufklappliste ist eigenes Fenster)
    $mrect = New-Object Win32T5+RECT
    [void][Win32T5]::GetWindowRect($h, [ref]$mrect)
    $w = $mrect.Right - $mrect.Left; $ht = $mrect.Bottom - $mrect.Top
    $bmp = New-Object System.Drawing.Bitmap($w, $ht)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($mrect.Left, $mrect.Top, 0, 0, (New-Object System.Drawing.Size($w, $ht)))
    $bmp.Save((Join-Path $PSScriptRoot 'check_combobox.png'), [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host 'Screenshot: check_combobox.png'
}

Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
