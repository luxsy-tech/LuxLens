# ============================================================================
#  LuxLens - Gui.ps1
#  Grafische Oberflaeche (Windows Forms): Analysis, Reparatur, Berichte
#  Layout mit TableLayoutPanel (groessenunabhaengig, keine Splitter-Fehler)
# ============================================================================

$script:GuiState = @{
    Async       = $null
    Run         = $null
    Result      = $null
    PerfLoaded  = $false
    AllFindings = New-Object System.Collections.ArrayList
    Controls    = @{}
    SelfPath    = $null
    SelfMode    = 'Script'   # 'Exe' oder 'Script'
}

# ------------------------------------------------------------------ Helfer
function Add-GuiLog {
    param($Box, [string]$Text, [string]$Color = 'WhiteSmoke')
    if (-not $Box) { return }
    try {
        $Box.SelectionStart = $Box.TextLength
        $Box.SelectionLength = 0
        $Box.SelectionColor = [System.Drawing.Color]::FromName($Color)
        $Box.AppendText($Text + [Environment]::NewLine)
        $Box.SelectionColor = $Box.ForeColor
        $Box.ScrollToCaret()
    } catch { }
}

function Get-SeverityRowStyle {
    # Wird nicht mehr fuer Flaeche, sondern fuer Textfarben genutzt
    param([string]$Severity)
    return (Get-SeverityText $Severity)
}

# ------------------------------------------------------------- Farbschema
# Dunkles Theme mit lila Akzenten (Passend zu den Luxbox-/LuxPic-Builds)
Add-Type -AssemblyName System.Drawing
$script:Theme = @{
    BgDark     = [System.Drawing.Color]::FromArgb(27, 29, 36)     # Fenster & Reiter (Anthrazit)
    BgPanel    = [System.Drawing.Color]::FromArgb(34, 37, 45)     # Panels, Gruppen, Leisten
    BgCard     = [System.Drawing.Color]::FromArgb(40, 44, 54)     # Karten, Kopfzeilen
    BgInput    = [System.Drawing.Color]::FromArgb(22, 24, 29)     # Textfelder, Listen
    Accent     = [System.Drawing.Color]::FromArgb(124, 58, 214)   # Lila (nur Akzente)
    AccentSoft = [System.Drawing.Color]::FromArgb(167, 139, 250)  # helles Lila (Sektionsmarken)
    AccentDark = [System.Drawing.Color]::FromArgb(76, 29, 149)    # dunkles Lila (Hover/Selection)
    Amber      = [System.Drawing.Color]::FromArgb(245, 158, 11)
    AmberDark  = [System.Drawing.Color]::FromArgb(217, 119, 6)
    Text       = [System.Drawing.Color]::FromArgb(230, 232, 236)  # Haupttext (neutral hellgrau)
    TextDim    = [System.Drawing.Color]::FromArgb(184, 189, 200)  # Gruppentitel, sekundaerer Text
    TextMuted  = [System.Drawing.Color]::FromArgb(138, 143, 155)  # Nebentext
    TextDark   = [System.Drawing.Color]::FromArgb(27, 29, 36)     # Text auf hellen Flaechen
    Border     = [System.Drawing.Color]::FromArgb(56, 60, 70)
    Danger     = [System.Drawing.Color]::FromArgb(163, 53, 62)
    DangerDark = [System.Drawing.Color]::FromArgb(120, 38, 45)
}

# Semantische Farben der Ergebnisliste (als Textfarbe im dunklen Theme)
function Get-SeverityText {
    param([string]$Severity)
    switch ($Severity) {
        'CRITICAL' { return [System.Drawing.Color]::FromArgb(255, 107, 107) }
        'HIGH'     { return [System.Drawing.Color]::FromArgb(255, 169, 77)  }
        'MEDIUM'   { return [System.Drawing.Color]::FromArgb(255, 212, 59)  }
        'LOW'      { return [System.Drawing.Color]::FromArgb(116, 192, 252) }
        'INFO'     { return [System.Drawing.Color]::FromArgb(173, 181, 189) }
        'OK'       { return [System.Drawing.Color]::FromArgb(105, 219, 124) }
        'SKIPPED'  { return [System.Drawing.Color]::FromArgb(134, 142, 150) }
        default    { return $script:Theme.Text }
    }
}

function Confirm-LuxDialog {
    # Bestaetigungsdialog (Ja/Nein) - immer im Vordergrund des Hauptfensters und
    # mit typisierten Enum-Werten. String-Werte wie 'Confirm' als MessageBoxIcon
    # sind ungueltig und lassen den Aufruf werfen - der Dialog erscheint dann nie
    # und die Aktion wird still abgebrochen.
    param([string]$Message, [string]$Caption = 'Confirm')
    $owner = [System.Windows.Forms.Form]::ActiveForm
    $btns = [System.Windows.Forms.MessageBoxButtons]::YesNo
    $icon = [System.Windows.Forms.MessageBoxIcon]::Question
    $r = if ($owner) {
        [System.Windows.Forms.MessageBox]::Show($owner, $Message, $Caption, $btns, $icon)
    } else {
        [System.Windows.Forms.MessageBox]::Show($Message, $Caption, $btns, $icon)
    }
    return ($r -eq [System.Windows.Forms.DialogResult]::Yes)
}

function New-GuiButton {
    param([string]$Text, [int]$Width = 120, [int]$Height = 30, [string]$Style = 'Secondary')
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Size = New-Object System.Drawing.Size($Width, $Height)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.Margin = New-Object System.Windows.Forms.Padding(4, 2, 4, 2)
    $b.UseMnemonic = $false
    switch ($Style) {
        'Primary' {
            $b.BackColor = $script:Theme.Accent
            $b.ForeColor = [System.Drawing.Color]::White
            $b.FlatAppearance.BorderColor = $script:Theme.AccentDark
            $b.FlatAppearance.MouseOverBackColor = $script:Theme.AccentDark
            $b.FlatAppearance.MouseDownBackColor = $script:Theme.AccentDark
            $b.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 10)
        }
        'Danger' {
            $b.BackColor = $script:Theme.Danger
            $b.ForeColor = [System.Drawing.Color]::White
            $b.FlatAppearance.BorderColor = $script:Theme.DangerDark
            $b.FlatAppearance.MouseOverBackColor = $script:Theme.DangerDark
        }
        'Dark' {
            $b.BackColor = $script:Theme.Accent
            $b.ForeColor = [System.Drawing.Color]::White
            $b.FlatAppearance.BorderColor = $script:Theme.AccentDark
            $b.FlatAppearance.MouseOverBackColor = $script:Theme.AccentDark
            $b.FlatAppearance.MouseDownBackColor = $script:Theme.AccentDark
        }
        default {
            $b.BackColor = $script:Theme.BgCard
            $b.ForeColor = $script:Theme.Text
            $b.FlatAppearance.BorderColor = $script:Theme.Border
            $b.FlatAppearance.MouseOverBackColor = $script:Theme.AccentDark
        }
    }
    return $b
}

function Set-ButtonEnabled {
    # "Weiches" Disable: bleibt sichtbar/lesbar (kein graues System-Disabled-Rendering)
    param($Button, [bool]$On, [string]$Style = 'Secondary')
    if (-not $Button) { return }
    $Button.Tag = $(if ($On) { 'on' } else { 'off' })
    if ($On) {
        switch ($Style) {
            'Primary' {
                $Button.BackColor = $script:Theme.Accent
                $Button.ForeColor = [System.Drawing.Color]::White
                $Button.FlatAppearance.BorderColor = $script:Theme.AccentDark
            }
            'Danger' {
                $Button.BackColor = $script:Theme.Danger
                $Button.ForeColor = [System.Drawing.Color]::White
                $Button.FlatAppearance.BorderColor = $script:Theme.DangerDark
            }
            default {
                $Button.BackColor = $script:Theme.BgCard
                $Button.ForeColor = $script:Theme.Text
                $Button.FlatAppearance.BorderColor = $script:Theme.Border
            }
        }
        $Button.Cursor = [System.Windows.Forms.Cursors]::Hand
    } else {
        $Button.BackColor = $script:Theme.BgPanel
        $Button.ForeColor = $script:Theme.TextMuted
        $Button.FlatAppearance.BorderColor = $script:Theme.Border
        $Button.Cursor = [System.Windows.Forms.Cursors]::Default
    }
}

function New-GuiGroup {
    param([string]$Text, [int]$Width, [int]$Height, [int]$X, [int]$Y)
    $g = New-Object System.Windows.Forms.GroupBox
    $g.Text = $Text
    $g.Size = New-Object System.Drawing.Size($Width, $Height)
    $g.Location = New-Object System.Drawing.Point($X, $Y)
    $g.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
    $g.ForeColor = $script:Theme.TextDim
    return $g
}

function Enable-DarkListView {
    # ListView im dunkel-lila Schema inkl. Spaltenkoepfen
    param($List)
    $List.OwnerDraw = $true
    $List.BackColor = $script:Theme.BgInput
    $List.ForeColor = $script:Theme.Text
    $List.Add_DrawColumnHeader({
        param($sender, $e)
        $brush = New-Object System.Drawing.SolidBrush($script:Theme.BgCard)
        $e.Graphics.FillRectangle($brush, $e.Bounds)
        $rect = New-Object System.Drawing.Rectangle(($e.Bounds.X + 6), $e.Bounds.Y, ($e.Bounds.Width - 8), $e.Bounds.Height)
        $font = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
        [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.Header.Text, $font, $rect, $script:Theme.TextDim, [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::Left -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix)
        $pen = New-Object System.Drawing.Pen($script:Theme.Border)
        $e.Graphics.DrawRectangle($pen, $e.Bounds.X, $e.Bounds.Y, ($e.Bounds.Width - 1), ($e.Bounds.Height - 1))
    })
    $List.Add_DrawItem({
        param($sender, $e)
        $bg = if (($e.ItemIndex % 2) -eq 0) { $script:Theme.BgInput } else { $script:Theme.BgPanel }
        if ($e.Item.Selected) { $bg = $script:Theme.AccentDark }
        $brush = New-Object System.Drawing.SolidBrush($bg)
        $e.Graphics.FillRectangle($brush, $e.Bounds)
        $rect = New-Object System.Drawing.Rectangle(($e.Bounds.X + 6), $e.Bounds.Y, ($e.Bounds.Width - 8), $e.Bounds.Height)
        [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $e.Item.Text, $sender.Font, $rect, $script:Theme.Text, [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::Left -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix)
    })
    $List.Add_DrawSubItem({
        param($sender, $e)
        $bg = if (($e.ItemIndex % 2) -eq 0) { $script:Theme.BgInput } else { $script:Theme.BgPanel }
        if ($e.Item.Selected) { $bg = $script:Theme.AccentDark }
        $brush = New-Object System.Drawing.SolidBrush($bg)
        $e.Graphics.FillRectangle($brush, $e.Bounds)
        $text = ''
        if ($e.Item.SubItems.Count -gt $e.ColumnIndex) { $text = $e.Item.SubItems[$e.ColumnIndex].Text }
        $rect = New-Object System.Drawing.Rectangle(($e.Bounds.X + 6), $e.Bounds.Y, ($e.Bounds.Width - 8), $e.Bounds.Height)
        $color = if ($e.ColumnIndex -eq 1) { $script:Theme.TextDim } else { $script:Theme.Text }
        [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $text, $sender.Font, $rect, $color, [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::Left -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix)
    })
    # Letzte Spalte auffuellen (verhindert hellen Reststreifen im Kopf)
    $List.Add_Resize({
        param($sender, $e)
        if ($sender.Columns.Count -gt 0) {
            $sum = 0
            for ($i = 0; $i -lt ($sender.Columns.Count - 1); $i++) { $sum += $sender.Columns[$i].Width }
            $last = $sender.ClientSize.Width - $sum - 6
            if ($last -gt 60) { $sender.Columns[$sender.Columns.Count - 1].Width = $last }
        }
    })
}

function Enable-DarkProgressBar {
    # Fortschrittsbalken im dunkel-lila Schema (Owner-Paint via Reflection)
    param($Prog)
    try {
        $flags = [System.Reflection.BindingFlags]::Instance -bor [System.Reflection.BindingFlags]::NonPublic
        $setStyle = $Prog.GetType().GetMethod('SetStyle', $flags)
        if ($setStyle) { $setStyle.Invoke($Prog, @([System.Windows.Forms.ControlStyles]::UserPaint, $true)) | Out-Null }
    } catch { }
    $Prog.Add_ValueChanged({ param($sender, $e) try { $sender.Invalidate() } catch { } })
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 120
    $timer.Tag = $Prog
    $timer.Add_Tick({
        param($sender, $e)
        try { if ($sender.Tag.Style -eq 'Marquee') { $sender.Tag.Invalidate() } } catch { }
    })
    $timer.Start()
    $Prog.Add_Paint({
        param($sender, $e)
        $r = $sender.ClientRectangle
        $e.Graphics.FillRectangle((New-Object System.Drawing.SolidBrush($script:Theme.BgInput)), $r)
        if ($sender.Style -eq 'Marquee') {
            $w = [int]($r.Width * 0.32)
            $off = [int]((([Environment]::TickCount / 8) % [Math]::Max(1, ($r.Width + $w))) - $w)
            $e.Graphics.FillRectangle((New-Object System.Drawing.SolidBrush($script:Theme.Accent)), $off, 0, $w, $r.Height)
        } else {
            $w = [int]($r.Width * ($sender.Value / [Math]::Max(1, $sender.Maximum)))
            if ($w -gt 0) { $e.Graphics.FillRectangle((New-Object System.Drawing.SolidBrush($script:Theme.Accent)), 0, 0, $w, $r.Height) }
        }
        $e.Graphics.DrawRectangle((New-Object System.Drawing.Pen($script:Theme.Border)), 0, 0, ($r.Width - 1), ($r.Height - 1))
    })
}

function Enable-DarkTabs {
    # Tab-Reiter im dunkel-lila Schema
    param($Tabs)
    $Tabs.DrawMode = 'OwnerDrawFixed'
    $Tabs.BackColor = $script:Theme.BgPanel
    # Heller Reststreifen rechts der Reiter uebermalen
    $Tabs.Add_Paint({
        param($sender, $e)
        if ($sender.TabPages.Count -gt 0) {
            $last = $sender.GetTabRect($sender.TabPages.Count - 1)
            $x = $last.Right
            if ($x -lt $sender.Width) {
                $strip = New-Object System.Drawing.Rectangle($x, 0, ($sender.Width - $x), $last.Bottom)
                $e.Graphics.FillRectangle((New-Object System.Drawing.SolidBrush($script:Theme.BgPanel)), $strip)
            }
        }
    })
    $Tabs.Add_DrawItem({
        param($sender, $e)
        $isSelected = ($e.Index -eq $sender.SelectedIndex)
        $bg = if ($isSelected) { $script:Theme.BgCard } else { $script:Theme.BgPanel }
        $brush = New-Object System.Drawing.SolidBrush($bg)
        $e.Graphics.FillRectangle($brush, $e.Bounds)
        if ($isSelected) {
            $accent = New-Object System.Drawing.SolidBrush($script:Theme.Accent)
            $e.Graphics.FillRectangle($accent, $e.Bounds.X, $e.Bounds.Y, $e.Bounds.Width, 3)
        }
        $tabText = ''
        if ($sender.TabPages.Count -gt $e.Index) { $tabText = $sender.TabPages[$e.Index].Text }
        $color = if ($isSelected) { $script:Theme.Text } else { $script:Theme.TextMuted }
        $rect = New-Object System.Drawing.Rectangle($e.Bounds.X, ($e.Bounds.Y + 3), $e.Bounds.Width, ($e.Bounds.Height - 3))
        [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $tabText, $sender.Font, $rect, $color, [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::HorizontalCenter -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix)
        # Hellen Reststreifen rechts des letzten Reiters uebermalen
        if ($e.Index -eq ($sender.TabPages.Count - 1) -and $e.Bounds.Right -lt $sender.Width) {
            $rest = New-Object System.Drawing.Rectangle($e.Bounds.Right, $e.Bounds.Y, ($sender.Width - $e.Bounds.Right), $e.Bounds.Height)
            $e.Graphics.FillRectangle((New-Object System.Drawing.SolidBrush($script:Theme.BgPanel)), $rest)
        }
    })
}

# ------------------------------------------------- Live-Monitor (Performance)
# WICHTIG: Alle Messungen laufen in einem Hintergrund-Thread (Runspace).
# Der UI-Thread zeichnet nur noch den letzten Snapshot - dadurch bleibt die App
# auch bei langsamen Zaehlern/WMI fluessig. CPU/RAM kommen per P/Invoke (sofort).

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class LuxPerf {
    [StructLayout(LayoutKind.Sequential)]
    public struct FT { public uint Low; public uint High; }
    [DllImport("kernel32.dll")]
    private static extern bool GetSystemTimes(out FT idle, out FT kernel, out FT user);
    [StructLayout(LayoutKind.Sequential)]
    public struct MEM {
        public uint Length; public uint Load;
        public ulong TotalPhys; public ulong AvailPhys; public ulong TotalPage; public ulong AvailPage;
        public ulong TotalVirt; public ulong AvailVirt; public ulong AvailExt;
    }
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GlobalMemoryStatusEx(ref MEM buf);
    public static long[] GetTimes() {
        FT i, k, u;
        GetSystemTimes(out i, out k, out u);
        return new long[] { ((long)i.High << 32) | i.Low, ((long)k.High << 32) | k.Low, ((long)u.High << 32) | u.Low };
    }
    public static uint GetMemLoad() {
        MEM m = new MEM();
        m.Length = (uint)Marshal.SizeOf(typeof(MEM));
        GlobalMemoryStatusEx(ref m);
        return m.Load;
    }
}
"@ -ErrorAction SilentlyContinue

$script:SamplerScript = {
    param($state)
    $last = $null
    while ($state['Running']) {
        try {
            # CPU (Delta der Systemzeiten) + RAM - per P/Invoke, praktisch sofort
            $t = [LuxPerf]::GetTimes()
            $cpu = 0
            if ($last) {
                $idleD = $t[0] - $last[0]
                $total = ($t[1] - $last[1]) + ($t[2] - $last[2])
                if ($total -gt 0) { $cpu = [int][Math]::Max(0, [Math]::Min(100, 100 - ($idleD / $total * 100))) }
            }
            $last = $t
            $ram = [int][LuxPerf]::GetMemLoad()

            # Disk-Queue + Netzwerk ueber Zaeler (darf langsam sein - laeuft im Hintergrund)
            $queue = $state['Queue']
            $net = $state['NetKBs']
            try {
                $c = Get-Counter -Counter @('\PhysicalDisk(_Total)\Current Disk Queue Length', '\Network Interface(*)\Bytes Total/sec') -SampleInterval 1 -MaxSamples 1 -ErrorAction Stop
                $q = $c.CounterSamples | Where-Object { $_.Path -match 'Queue' } | Select-Object -First 1
                if ($q) { $queue = [math]::Round([double]$q.CookedValue, 2) }
                $nb = ($c.CounterSamples | Where-Object { $_.Path -match 'Bytes Total' } | Measure-Object -Property CookedValue -Sum).Sum
                if ($null -ne $nb) { $net = [int]($nb / 1KB) }
            } catch { }
            $state['Queue'] = $queue
            $state['NetKBs'] = $net
            $state['Sample'] = @{ Cpu = $cpu; Ram = $ram; Queue = $queue; NetKBs = $net; At = (Get-Date) }
        } catch { }
        Start-Sleep -Seconds 3
    }
}

function Start-LuxSampler {
    if ($script:GuiState.Sampler) { return }
    try {
        $state = [hashtable]::Synchronized(@{ Running = $true; Sample = $null; Queue = 0; NetKBs = 0 })
        $rs = [runspacefactory]::CreateRunspace()
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        $null = $ps.AddScript($script:SamplerScript).AddArgument($state)
        $handle = $ps.BeginInvoke()
        $script:GuiState.Sampler = @{ State = $state; PS = $ps; RS = $rs; Handle = $handle }
    } catch {
        $script:GuiState.Sampler = $null
    }
}

function Stop-LuxSampler {
    $s = $script:GuiState.Sampler
    if (-not $s) { return }
    $script:GuiState.Sampler = $null
    try { $s.State['Running'] = $false } catch { }
    try { $s.PS.Stop() } catch { }
    try { $s.PS.Dispose() } catch { }
    try { $s.RS.Close(); $s.RS.Dispose() } catch { }
}

function Get-LiveSnapshot {
    # Liefert den letzten Snapshot des Hintergrund-Samplers (sofort, blockiert nie)
    $s = $script:GuiState.Sampler
    if (-not $s) { return $null }
    try { return $s.State['Sample'] } catch { return $null }
}

function Read-FileTail {
    param([string]$Path, [hashtable]$State, [string]$Key)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @() }
    $fs = $null
    try {
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        if ($fs.Length -le [int64]$State[$Key]) { return @() }
        $fs.Seek([int64]$State[$Key], 'Begin') | Out-Null
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
        $text = $sr.ReadToEnd()
        $State[$Key] = $fs.Position
        return @($text -split "`r?`n" | Where-Object { $_ -ne '' })
    } catch {
        return @()
    } finally {
        if ($fs) { try { $fs.Close() } catch { } }
    }
}

function Start-GuiProcess {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$Arguments = @(),
        [scriptblock]$OnOutput,
        [scriptblock]$OnCompleted,
        [System.Text.Encoding]$Encoding
    )
    if ($script:GuiState.Async) {
        [System.Windows.Forms.MessageBox]::Show('An operation is already running.', 'Note', 'OK', 'Information') | Out-Null
        return
    }
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $FilePath
        $psi.Arguments = ($Arguments -join ' ')
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        if ($Encoding) {
            $psi.StandardOutputEncoding = $Encoding
            $psi.StandardErrorEncoding = $Encoding
        }
        $p = New-Object System.Diagnostics.Process
        $p.StartInfo = $psi
        $p.Start() | Out-Null
    } catch {
        [System.Windows.Forms.MessageBox]::Show(("Could not start the operation: {0}" -f $_.Exception.Message), 'Error', 'OK', 'Error') | Out-Null
        return
    }

    $state = @{
        Process     = $p
        OutTask     = $p.StandardOutput.ReadLineAsync()
        ErrTask     = $p.StandardError.ReadLineAsync()
        OnOutput    = $OnOutput
        OnCompleted = $OnCompleted
        Timer       = $null
    }
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 250
    $timer.Add_Tick({
        $s = $script:GuiState.Async
        if (-not $s) { return }
        $newLines = New-Object System.Collections.ArrayList
        while ($s.OutTask -and $s.OutTask.IsCompleted -and -not $s.OutTask.IsFaulted) {
            $line = $s.OutTask.Result
            if ($null -eq $line) { $s.OutTask = $null; break }
            [void]$newLines.Add(@{ T = 'out'; L = $line })
            $s.OutTask = $s.Process.StandardOutput.ReadLineAsync()
        }
        while ($s.ErrTask -and $s.ErrTask.IsCompleted -and -not $s.ErrTask.IsFaulted) {
            $line = $s.ErrTask.Result
            if ($null -eq $line) { $s.ErrTask = $null; break }
            [void]$newLines.Add(@{ T = 'err'; L = $line })
            $s.ErrTask = $s.Process.StandardError.ReadLineAsync()
        }
        foreach ($item in $newLines) {
            if ($s.OnOutput) {
                try { & $s.OnOutput $item.L $item.T } catch { }
            }
        }
        if ($s.Process.HasExited -and -not $s.OutTask -and -not $s.ErrTask) {
            $s.Timer.Stop()
            $script:GuiState.Async = $null
            if ($s.OnCompleted) {
                try { & $s.OnCompleted $s.Process.ExitCode } catch { }
            }
        }
    })
    $state.Timer = $timer
    $script:GuiState.Async = $state
    $timer.Start()
}

function Stop-GuiProcess {
    $s = $script:GuiState.Async
    if ($s -and $s.Process) {
        try { $s.Process.Kill() } catch { }
    }
}

function Start-GuiEncodedCommand {
    # Startet powershell.exe mit einem kodierten Befehl (anfuehrungsfehler-sicher)
    param(
        [Parameter(Mandatory)][string]$Command,
        [scriptblock]$OnOutput,
        [scriptblock]$OnCompleted,
        [switch]$OemOutput
    )
    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($Command))
    $enc = if ($OemOutput) { [System.Text.Encoding]::GetEncoding([System.Console]::OutputEncoding.CodePage) } else { [System.Text.Encoding]::UTF8 }
    Start-GuiProcess -FilePath 'powershell.exe' -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $b64) -Encoding $enc -OnOutput $OnOutput -OnCompleted $OnCompleted
}

function Add-FindingRow {
    param($Grid, $Finding)
    $idx = $Grid.Rows.Add($Finding.Severity, $Finding.Category, $Finding.Id, $Finding.Title)
    $row = $Grid.Rows[$idx]
    # Dunkle Zeilen, Schweregrad als farbiger Text in der ersten Spalte
    $row.DefaultCellStyle.BackColor = if (($idx % 2) -eq 0) { $script:Theme.BgInput } else { $script:Theme.BgPanel }
    $row.DefaultCellStyle.ForeColor = $script:Theme.Text
    $row.Cells[0].Style.ForeColor = (Get-SeverityText $Finding.Severity)
    $row.Cells[0].Style.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
    $row.Tag = $Finding
}

function Refresh-FindingGrid {
    $g = $script:GuiState.Controls
    $grid = $g.gridFindings
    $grid.Rows.Clear()
    $filter = $g.cmbFilter.SelectedIndex
    $shown = 0
    foreach ($f in @($script:GuiState.AllFindings)) {
        $show = $true
        switch ($filter) {
            1 { $show = ($f.Severity -in @('CRITICAL', 'HIGH', 'MEDIUM')) }
            2 { $show = ($f.Severity -in @('CRITICAL', 'HIGH')) }
            3 { $show = ($f.Severity -notin @('OK', 'SKIPPED')) }
            4 { $show = ($f.Severity -eq 'OK') }
        }
        if ($show) { Add-FindingRow $grid $f; $shown++ }
    }
    $g.lblResultCount.Text = ("Matches: {0} of {1}" -f $shown, @($script:GuiState.AllFindings).Count)
}

function Add-PerfActivity {
    # Sichtbares Aktivitaetsprotokoll im Performance-Reiter: Jede Aktion wird
    # mit Zeitstempel protokolliert - der User sieht sofort, dass etwas passiert
    param([string]$Message, [string]$Level = 'Info')
    $g = $script:GuiState.Controls
    $icon = switch ($Level) { 'Ok' { '[ OK ]' } 'Warn' { '[WARN]' } 'Error' { '[ERR ]' } 'Busy' { '[ .. ]' } default { '[ -- ]' } }
    $line = ('{0}  {1}  {2}' -f (Get-Date).ToString('HH:mm:ss'), $icon, $Message)
    if ($g.txtPerfLog) {
        $g.txtPerfLog.AppendText($line + "`r`n")
        $g.txtPerfLog.SelectionStart = $g.txtPerfLog.TextLength
        $g.txtPerfLog.ScrollToCaret()
    }
    $color = switch ($Level) {
        'Ok'    { [System.Drawing.Color]::FromArgb(105, 219, 124) }
        'Warn'  { $script:Theme.Amber }
        'Error' { [System.Drawing.Color]::FromArgb(255, 107, 107) }
        'Busy'  { $script:Theme.AccentSoft }
        default { $script:Theme.TextDim }
    }
    if ($g.lblPerfStatus) {
        $g.lblPerfStatus.Text = $Message
        $g.lblPerfStatus.ForeColor = $color
    }
    if ($g.lblPerfDot) { $g.lblPerfDot.ForeColor = $color }
}

function Set-PerfBusy {
    # Waehrend einer Aktion: Waechser-Cursor, Buttons gesperrt, Statuszeile sichtbar
    param([bool]$Busy, [string]$Message = '')
    $g = $script:GuiState.Controls
    foreach ($b in @($script:GuiState.PerfActionButtons)) {
        if ($b) { $b.Enabled = -not $Busy }
    }
    if ($g.btnPerfRefresh) { $g.btnPerfRefresh.Enabled = -not $Busy }
    $frm = [System.Windows.Forms.Form]::ActiveForm
    if ($frm) { $frm.UseWaitCursor = $Busy }
    if ($Message) { Add-PerfActivity -Message $Message -Level $(if ($Busy) { 'Busy' } else { 'Ok' }) }
    [System.Windows.Forms.Application]::DoEvents()
}

function Update-PerformanceState {
    $g = $script:GuiState.Controls
    if (-not $g.perfList) { return }
    try {
        $state = Get-PerformanceState
        $g.perfList.BeginUpdate()
        $g.perfList.Items.Clear()
        foreach ($k in $state.Keys) {
            $item = New-Object System.Windows.Forms.ListViewItem([string]$k)
            [void]$item.SubItems.Add([string]$state[$k])
            [void]$g.perfList.Items.Add($item)
        }
        $g.perfList.EndUpdate()
        $g.statusLabel.Text = 'Performance state refreshed.'
    } catch {
        $g.perfList.EndUpdate()
        [System.Windows.Forms.MessageBox]::Show(("Cannot read state: {0}" -f $_.Exception.Message), 'Performance', 'OK', 'Warning') | Out-Null
    }
}

function Get-RepairActionList {
    return @(
        @{ Key = 'sfc';          Group = 'Windows System Files'; Name = 'SFC - Check & repair system files'; NeedsReboot = $false;
           Script = 'Write-Host "Running SFC - this takes about 10-20 minutes ..."; sfc.exe /scannow';
           Desc = 'Checks all protected Windows system files and replaces corrupted ones.' }
        @{ Key = 'dism_check';   Group = 'Windows System Files'; Name = 'DISM - Check image health'; NeedsReboot = $false;
           Script = 'Dism.exe /Online /Cleanup-Image /CheckHealth';
           Desc = 'Quick check whether the Windows image is marked as corrupted (approx. 1-2 min).' }
        @{ Key = 'dism_scan';    Group = 'Windows System Files'; Name = 'DISM - Scan image thoroughly'; NeedsReboot = $false;
           Script = 'Dism.exe /Online /Cleanup-Image /ScanHealth';
           Desc = 'Searches the Windows image for corrupted components (approx. 5-15 min).' }
        @{ Key = 'dism_repair';  Group = 'Windows System Files'; Name = 'DISM - Repair Windows image'; NeedsReboot = $false;
           Script = 'Dism.exe /Online /Cleanup-Image /RestoreHealth';
           Desc = 'Repairs the Windows image via Windows Update/WSUS (approx. 10-30 min).' }
        @{ Key = 'dism_sfc';     Group = 'Windows System Files'; Name = 'Full repair (DISM + SFC)'; NeedsReboot = $false;
           Script = 'Write-Host "Step 1/2: DISM /RestoreHealth ..."; Dism.exe /Online /Cleanup-Image /RestoreHealth; Write-Host ""; Write-Host "Step 2/2: sfc /scannow ..."; sfc.exe /scannow; Write-Host "Full repair completed."';
           Desc = 'Recommended order for corrupted system files: image first, then system files (approx. 20-60 min).' }
        @{ Key = 'dism_cleanup'; Group = 'Windows System Files'; Name = 'Clean up component store'; NeedsReboot = $false;
           Script = 'Dism.exe /Online /Cleanup-Image /StartComponentCleanup';
           Desc = 'Removes outdated components and often frees several GB on C: (approx. 10-20 min).' }

        @{ Key = 'chkdsk';       Group = 'Storage'; Name = 'chkdsk - Check drive (C:)'; NeedsReboot = $true;
           Script = 'cmd.exe /c "echo y| chkdsk C: /f"';
           Desc = 'Checks the file system for errors. On C: the check runs at the next restart.' }
        @{ Key = 'temp';         Group = 'Storage'; Name = 'Clean up TEMP files'; NeedsReboot = $false;
           Script = '$before = (Get-PSDrive C).Free; Get-ChildItem $env:TEMP -Recurse -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue; $after = (Get-PSDrive C).Free; "Freed: {0:N1} MB" -f (($after - $before) / 1MB)';
           Desc = 'Deletes temporary files of the current user and shows the freed space.' }

        @{ Key = 'flushdns';     Group = 'Network'; Name = 'Flush DNS cache & re-register'; NeedsReboot = $false;
           Script = 'ipconfig.exe /flushdns; ipconfig.exe /registerdns; "DNS cache flushed, re-registration triggered."';
           Desc = 'Helps with DNS resolution problems and outdated entries.' }
        @{ Key = 'winsock';      Group = 'Network'; Name = 'Reset Winsock'; NeedsReboot = $true;
           Script = 'netsh.exe winsock reset';
           Desc = 'Resets the Winsock catalog. Restart required!' }
        @{ Key = 'tcpip';        Group = 'Network'; Name = 'Reset TCP/IP stack'; NeedsReboot = $true;
           Script = 'netsh.exe int ip reset';
           Desc = 'Resets TCP/IP. Restart required! Static IP settings may be lost.' }

        @{ Key = 'wu_reset';     Group = 'Windows Update'; Name = 'Reset Windows Update components'; NeedsReboot = $false;
           Script = 'Stop-Service wuauserv,bits,cryptsvc -Force; Rename-Item "$env:SystemRoot\SoftwareDistribution" "SoftwareDistribution.bak" -Force -ErrorAction SilentlyContinue; Rename-Item "$env:SystemRoot\System32\catroot2" "catroot2.bak" -Force -ErrorAction SilentlyContinue; Start-Service bits,cryptsvc,wuauserv; "Windows Update components have been reset."';
           Desc = 'Repairs hanging/broken Windows Update scans by resetting the update database.' }
        @{ Key = 'wu_scan';      Group = 'Windows Update'; Name = 'Search for Windows updates'; NeedsReboot = $false;
           Script = 'UsoClient.exe StartScan; "Search started - results under Settings > Windows Update."';
           Desc = 'Starts a search for Windows updates.' }

        @{ Key = 'time';         Group = 'Time & Domain'; Name = 'Repair time synchronization'; NeedsReboot = $false;
           Script = 'w32tm.exe /config /syncfromflags:domhier /update; Restart-Service W32Time; w32tm.exe /resync /force; w32tm.exe /query /status';
           Desc = 'Sets time synchronization to the domain hierarchy and syncs immediately (important for Kerberos/RDP).' }
        @{ Key = 'securechannel'; Group = 'Time & Domain'; Name = 'Repair secure channel (domain)'; NeedsReboot = $false;
           Script = 'Test-ComputerSecureChannel -Repair -Verbose';
           Desc = 'Repairs the secure channel to the domain controller when domain logons fail.' }

        @{ Key = 'rdp_nla';      Group = 'Quick Fixes'; Name = 'RDP: Enforce NLA'; NeedsReboot = $false;
           Script = 'Set-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp" -Name UserAuthentication -Value 1; Enable-NetFirewallRule -DisplayGroup "Remotedesktop" -ErrorAction SilentlyContinue; "NLA is now enforced."';
           Desc = 'Enforces Network Level Authentication for Remote Desktop (security improvement).' }
        @{ Key = 'smb1';         Group = 'Quick Fixes'; Name = 'Disable SMBv1'; NeedsReboot = $false;
           Script = 'Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force; "SMBv1 is disabled."';
           Desc = 'Disables the outdated and insecure SMBv1 protocol.' }
        @{ Key = 'smbsign';      Group = 'Quick Fixes'; Name = 'Enforce SMB signing'; NeedsReboot = $false;
           Script = 'Set-SmbServerConfiguration -RequireSecuritySignature $true -Force; "SMB signing is enforced."';
           Desc = 'Enforces the SMB signature (protection against man-in-the-middle/relay attacks).' }
    )
}

# ------------------------------------------------------------- Hauptfenster
function Show-LuxLensGui {
    param(
        [string]$SelfPath,
        [string]$SelfMode = 'Script'
    )

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $script:GuiState.SelfPath = $SelfPath
    $script:GuiState.SelfMode = $SelfMode
    $appDir = $null
    try { if ($SelfPath) { $appDir = Split-Path -Parent $SelfPath } } catch { }
    if (-not $appDir) { $appDir = $env:TEMP }
    $script:GuiState.PerfBackupRoot = Join-Path $appDir 'Backups\Performance'

    # ------------------------------------------------------------------ Form
    $work = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'LuxLens  -  Windows Diagnostics & Repair'
    $form.Size = New-Object System.Drawing.Size([Math]::Min(1360, $work.Width - 40), [Math]::Min(900, $work.Height - 60))
    $form.MinimumSize = New-Object System.Drawing.Size(1020, 700)
    $form.StartPosition = 'CenterScreen'
    $form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $form.BackColor = $script:Theme.BgDark
    $form.ForeColor = $script:Theme.Text
    $form.AutoScaleMode = 'Dpi'
    try {
        if ($SelfPath -and (Test-Path -LiteralPath $SelfPath)) {
            $form.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon($SelfPath)
        }
    } catch { }

    # ------------------------------------------------------------- Kopfzeile
    $header = New-Object System.Windows.Forms.Panel
    $header.Dock = 'Top'
    $header.Height = 66
    $header.BackColor = $script:Theme.BgPanel
    # Dunkler Verlauf mit schmalem lila Akzentstreifen
    $header.Add_Paint({
        param($sender, $e)
        $grad = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
            $sender.ClientRectangle,
            [System.Drawing.Color]::FromArgb(38, 41, 50), [System.Drawing.Color]::FromArgb(24, 26, 32),
            [System.Drawing.Drawing2D.LinearGradientMode]::Vertical)
        $e.Graphics.FillRectangle($grad, $sender.ClientRectangle)
        $accentBrush = New-Object System.Drawing.SolidBrush($script:Theme.Accent)
        $e.Graphics.FillRectangle($accentBrush, 0, ($sender.Height - 4), $sender.Width, 4)
    })

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text = 'LuxLens'
    $lblTitle.Font = New-Object System.Drawing.Font('Segoe UI', 18, [System.Drawing.FontStyle]::Bold)
    $lblTitle.ForeColor = [System.Drawing.Color]::White
    $lblTitle.AutoSize = $true
    $lblTitle.Location = New-Object System.Drawing.Point(20, 6)
    $header.Controls.Add($lblTitle)

    $lblSub = New-Object System.Windows.Forms.Label
    $lblSub.Text = 'Windows analysis, troubleshooting & repair tools'
    $lblSub.UseMnemonic = $false
    $lblSub.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lblSub.ForeColor = [System.Drawing.Color]::FromArgb(148, 163, 184)
    $lblSub.AutoSize = $true
    $lblSub.Location = New-Object System.Drawing.Point(22, 40)
    $header.Controls.Add($lblSub)

    $lblVersion = New-Object System.Windows.Forms.Label
    $lblVersion.Text = ("v{0}" -f $script:ToolVersion)
    $lblVersion.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $lblVersion.ForeColor = $script:Theme.TextMuted
    $lblVersion.AutoSize = $true
    $lblVersion.Location = New-Object System.Drawing.Point(170, 42)
    $header.Controls.Add($lblVersion)

    $btnAdmin = New-Object System.Windows.Forms.Button
    $btnAdmin.Text = 'Restart as Administrator'
    $btnAdmin.Size = New-Object System.Drawing.Size(200, 34)
    $btnAdmin.Location = New-Object System.Drawing.Point(($form.ClientSize.Width - 220), 16)
    $btnAdmin.Anchor = 'Top,Right'
    $btnAdmin.FlatStyle = 'Flat'
    $btnAdmin.BackColor = $script:Theme.BgCard
    $btnAdmin.ForeColor = $script:Theme.Text
    $btnAdmin.FlatAppearance.BorderColor = $script:Theme.Border
    $btnAdmin.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
    $btnAdmin.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnAdmin.Add_Click({
        param($sender, $e)
        try {
            if ($script:GuiState.SelfMode -eq 'Exe') {
                Start-Process -FilePath $script:GuiState.SelfPath -Verb RunAs
            } else {
                Start-Process -FilePath 'powershell.exe' -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $script:GuiState.SelfPath) -Verb RunAs
            }
            [System.Windows.Forms.Application]::Exit()
        } catch {
            [System.Windows.Forms.MessageBox]::Show(("Restart with admin rights failed: {0}" -f $_.Exception.Message), 'Note', 'OK', 'Warning') | Out-Null
        }
    })
    $header.Controls.Add($btnAdmin)

    # ------------------------------------------------------------- Statusleiste
    $status = New-Object System.Windows.Forms.StatusStrip
    $status.BackColor = $script:Theme.BgPanel
    $statusLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
    $statusLabel.Text = 'Bereit'
    $statusLabel.Spring = $true
    $statusLabel.ForeColor = $script:Theme.TextMuted
    $statusLabel.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $status.Items.Add($statusLabel) | Out-Null

    # ------------------------------------------------------------- Tabs
    $tabs = New-Object System.Windows.Forms.TabControl
    $tabs.Dock = 'Fill'
    $tabs.Padding = New-Object System.Drawing.Point(14, 6)
    $tabs.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9.5)
    # WICHTIG: Fill-Control zuerst hinzufuegen, dann die Rand-Controls
    # (WinForms dockt in umgekehrter Reihenfolge der Controls-Collection)
    Enable-DarkTabs $tabs
    $form.Controls.Add($tabs)
    $form.Controls.Add($header)
    $form.Controls.Add($status)

    # ===================================================== TAB 1: Analysis
    $tabAnalysis = New-Object System.Windows.Forms.TabPage
    $tabAnalysis.Text = '  Analysis  '
    $tabAnalysis.BackColor = $script:Theme.BgDark
    $tabAnalysis.Padding = New-Object System.Windows.Forms.Padding(8)
    $tabs.TabPages.Add($tabAnalysis)

    $layoutMain = New-Object System.Windows.Forms.TableLayoutPanel
    $layoutMain.Dock = 'Fill'
    $layoutMain.ColumnCount = 2
    $layoutMain.RowCount = 1
    [void]$layoutMain.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Absolute, 348)))
    [void]$layoutMain.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    $tabAnalysis.Controls.Add($layoutMain)

    # ---- Linke Leiste
    $leftScroll = New-Object System.Windows.Forms.Panel
    $leftScroll.Dock = 'Fill'
    $leftScroll.AutoScroll = $true
    $leftScroll.Padding = New-Object System.Windows.Forms.Padding(2)
    $layoutMain.Controls.Add($leftScroll, 0, 0)

    $grpScope = New-GuiGroup 'Check Areas' 314 286 2 2
    $leftScroll.Controls.Add($grpScope)

    $chkAll = New-Object System.Windows.Forms.CheckBox
    $chkAll.Text = 'All Areas (recommended)'
    $chkAll.Checked = $true
    $chkAll.Location = New-Object System.Drawing.Point(14, 22)
    $chkAll.Size = New-Object System.Drawing.Size(288, 22)
    $chkAll.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
    $chkAll.ForeColor = $script:Theme.Text
    $grpScope.Controls.Add($chkAll)

    $scopeDefs = @(
        @{ K = 'System';    T = 'System & Windows Updates' },
        @{ K = 'EventLog';  T = 'Event Logs' },
        @{ K = 'AD';        T = 'Active Directory / DC' },
        @{ K = 'RDP';       T = 'RDP / RDS' },
        @{ K = 'SQL';       T = 'SQL Server' },
        @{ K = 'SAP';       T = 'SAP Business One' },
        @{ K = 'Network';   T = 'Network & Firewall' },
        @{ K = 'Storage';   T = 'Storage & Backup' },
        @{ K = 'Security';  T = 'Security' },
        @{ K = 'Tasks';     T = 'Services & Scheduled Tasks' },
        @{ K = 'Perf';      T = 'Performance Diagnosis' }
    )
    $y = 48
    foreach ($s in $scopeDefs) {
        $chk = New-Object System.Windows.Forms.CheckBox
        $chk.Text = $s.T
        $chk.UseMnemonic = $false
        $chk.Location = New-Object System.Drawing.Point(22, $y)
        $chk.Size = New-Object System.Drawing.Size(280, 20)
        $chk.Checked = $false
        $chk.ForeColor = $script:Theme.Text
        $chk.Name = ('chk' + $s.K)
        $grpScope.Controls.Add($chk)
        $script:GuiState.Controls[$chk.Name] = $chk
        # Bei Einzelauswahl "Alle Categorye" abwaehlen (ohne Sperr-Rendering)
        $chk.Add_CheckedChanged({
            param($sender, $e)
            if ($sender.Checked -and $script:GuiState.Controls.chkAll.Checked) {
                $script:GuiState.Controls.chkAll.Checked = $false
            }
        })
        $y += 21
    }

    $chkAll.Add_CheckedChanged({
        param($sender, $e)
        if ($sender.Checked) {
            foreach ($k in @('System', 'EventLog', 'AD', 'RDP', 'SQL', 'SAP', 'Network', 'Storage', 'Security', 'Tasks', 'Perf')) {
                $c = $script:GuiState.Controls[('chk' + $k)]
                if ($c -and $c.Checked) { $c.Checked = $false }
            }
        }
    })

    $grpOpt = New-GuiGroup 'Options' 314 192 2 292
    $leftScroll.Controls.Add($grpOpt)

    $lblEv = New-Object System.Windows.Forms.Label
    $lblEv.Text = 'Event logs of the last days:'
    $lblEv.Location = New-Object System.Drawing.Point(14, 26)
    $lblEv.Size = New-Object System.Drawing.Size(216, 20)
    $grpOpt.Controls.Add($lblEv)
    $numEventDays = New-Object System.Windows.Forms.NumericUpDown
    $numEventDays.Location = New-Object System.Drawing.Point(240, 23)
    $numEventDays.Size = New-Object System.Drawing.Size(58, 24)
    $numEventDays.Minimum = 1; $numEventDays.Maximum = 90; $numEventDays.Value = 7
    $numEventDays.BackColor = $script:Theme.BgInput
    $numEventDays.ForeColor = $script:Theme.Text
    $grpOpt.Controls.Add($numEventDays)

    $lblLog = New-Object System.Windows.Forms.Label
    $lblLog.Text = 'SAP logs of the last days:'
    $lblLog.Location = New-Object System.Drawing.Point(14, 52)
    $lblLog.Size = New-Object System.Drawing.Size(216, 20)
    $grpOpt.Controls.Add($lblLog)
    $numLogDays = New-Object System.Windows.Forms.NumericUpDown
    $numLogDays.Location = New-Object System.Drawing.Point(240, 49)
    $numLogDays.Size = New-Object System.Drawing.Size(58, 24)
    $numLogDays.Minimum = 1; $numLogDays.Maximum = 90; $numLogDays.Value = 7
    $numLogDays.BackColor = $script:Theme.BgInput
    $numLogDays.ForeColor = $script:Theme.Text
    $grpOpt.Controls.Add($numLogDays)

    $chkQuick = New-Object System.Windows.Forms.CheckBox
    $chkQuick.Text = 'Quick mode (less thorough)'
    $chkQuick.UseMnemonic = $false
    $chkQuick.Location = New-Object System.Drawing.Point(14, 80)
    $chkQuick.Size = New-Object System.Drawing.Size(288, 22)
    $grpOpt.Controls.Add($chkQuick)

    $chkZip = New-Object System.Windows.Forms.CheckBox
    $chkZip.Text = 'Create ZIP archive (for AI/support)'
    $chkZip.UseMnemonic = $false
    $chkZip.Location = New-Object System.Drawing.Point(14, 106)
    $chkZip.Size = New-Object System.Drawing.Size(288, 22)
    $chkZip.Checked = $true
    $grpOpt.Controls.Add($chkZip)

    $chkDeep = New-Object System.Windows.Forms.CheckBox
    $chkDeep.Text = 'Deep Scan (extended analyses)'
    $chkDeep.UseMnemonic = $false
    $chkDeep.Location = New-Object System.Drawing.Point(14, 132)
    $chkDeep.Size = New-Object System.Drawing.Size(288, 22)
    $chkDeep.Checked = $false
    $grpOpt.Controls.Add($chkDeep)

    $chkAnon = New-Object System.Windows.Forms.CheckBox
    $chkAnon.Text = 'Anonymize data for the AI (GDPR)'
    $chkAnon.UseMnemonic = $false
    $chkAnon.Location = New-Object System.Drawing.Point(14, 158)
    $chkAnon.Size = New-Object System.Drawing.Size(288, 22)
    $chkAnon.Checked = $true
    $grpOpt.Controls.Add($chkAnon)

    $btnStart = New-GuiButton 'Start Analysis' 314 50 'Primary'
    $btnStart.Location = New-Object System.Drawing.Point(2, 490)
    $btnStart.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 11.5)
    $leftScroll.Controls.Add($btnStart)

    $btnCancel = New-GuiButton 'Cancel Running Analysis' 314 32 'Danger'
    $btnCancel.Location = New-Object System.Drawing.Point(2, 544)
    Set-ButtonEnabled $btnCancel $false 'Danger'
    $leftScroll.Controls.Add($btnCancel)

    $grpInfo = New-GuiGroup 'System Info' 314 140 2 580
    $leftScroll.Controls.Add($grpInfo)
    $lblSysInfo = New-Object System.Windows.Forms.Label
    $lblSysInfo.Location = New-Object System.Drawing.Point(12, 22)
    $lblSysInfo.Size = New-Object System.Drawing.Size(292, 110)
    $lblSysInfo.Text = 'Collecting system info ...'
    $lblSysInfo.Font = New-Object System.Drawing.Font('Consolas', 8.5)
    $lblSysInfo.ForeColor = $script:Theme.TextDim
    $grpInfo.Controls.Add($lblSysInfo)

    # ---- Rechte Seite
    $layoutRight = New-Object System.Windows.Forms.TableLayoutPanel
    $layoutRight.Dock = 'Fill'
    $layoutRight.ColumnCount = 1
    $layoutRight.RowCount = 3
    [void]$layoutRight.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 22)))
    [void]$layoutRight.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 32)))
    [void]$layoutRight.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 68)))
    $layoutRight.Padding = New-Object System.Windows.Forms.Padding(4, 0, 0, 0)
    $layoutMain.Controls.Add($layoutRight, 1, 0)

    $progAnalysis = New-Object System.Windows.Forms.ProgressBar
    $progAnalysis.Dock = 'Fill'
    $progAnalysis.Style = 'Continuous'
    $progAnalysis.Margin = New-Object System.Windows.Forms.Padding(0, 2, 2, 4)
    Enable-DarkProgressBar $progAnalysis
    $layoutRight.Controls.Add($progAnalysis, 0, 0)

    $grpLog = New-Object System.Windows.Forms.GroupBox
    $grpLog.Text = '  Live Log  '
    $grpLog.Dock = 'Fill'
    $grpLog.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
    $grpLog.ForeColor = $script:Theme.TextDim
    $grpLog.Margin = New-Object System.Windows.Forms.Padding(0, 2, 2, 4)
    $layoutRight.Controls.Add($grpLog, 0, 1)

    $txtLog = New-Object System.Windows.Forms.RichTextBox
    $txtLog.Dock = 'Fill'
    $txtLog.ReadOnly = $true
    $txtLog.Font = New-Object System.Drawing.Font('Consolas', 9)
    $txtLog.BackColor = $script:Theme.BgInput
    $txtLog.ForeColor = $script:Theme.Text
    $txtLog.BorderStyle = 'None'
    $txtLog.Margin = New-Object System.Windows.Forms.Padding(8)
    $grpLog.Controls.Add($txtLog)

    $grpRes = New-Object System.Windows.Forms.GroupBox
    $grpRes.Text = '  Results  '
    $grpRes.Dock = 'Fill'
    $grpRes.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
    $grpRes.ForeColor = $script:Theme.TextDim
    $grpRes.Margin = New-Object System.Windows.Forms.Padding(0, 0, 2, 0)
    $layoutRight.Controls.Add($grpRes, 0, 2)

    $layoutRes = New-Object System.Windows.Forms.TableLayoutPanel
    $layoutRes.Dock = 'Fill'
    $layoutRes.ColumnCount = 1
    $layoutRes.RowCount = 3
    [void]$layoutRes.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 36)))
    [void]$layoutRes.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$layoutRes.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 126)))
    $grpRes.Controls.Add($layoutRes)

    $resTop = New-Object System.Windows.Forms.Panel
    $resTop.Dock = 'Fill'
    $layoutRes.Controls.Add($resTop, 0, 0)

    $lblFilter = New-Object System.Windows.Forms.Label
    $lblFilter.Text = 'Filter:'
    $lblFilter.Location = New-Object System.Drawing.Point(6, 9)
    $lblFilter.Size = New-Object System.Drawing.Size(58, 20)
    $resTop.Controls.Add($lblFilter)

    $cmbFilter = New-Object System.Windows.Forms.ComboBox
    $cmbFilter.Location = New-Object System.Drawing.Point(66, 5)
    $cmbFilter.Size = New-Object System.Drawing.Size(240, 24)
    $cmbFilter.DropDownStyle = 'DropDownList'
    $cmbFilter.BackColor = $script:Theme.BgCard
    $cmbFilter.ForeColor = $script:Theme.Text
    $cmbFilter.FlatStyle = 'Flat'
    # Owner-Draw: Aufklappliste haelt sonst schwarze Schrift auf schwarzem Grund
    $cmbFilter.DrawMode = 'OwnerDrawFixed'
    $cmbFilter.ItemHeight = 22
    $cmbFilter.Add_DrawItem({
        param($sender, $e)
        if ($e.Index -lt 0) { return }
        $g = $e.Graphics
        $isSelected = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
        $bg = if ($isSelected) { $script:Theme.AccentDark } else { $script:Theme.BgCard }
        $g.FillRectangle((New-Object System.Drawing.SolidBrush($bg)), $e.Bounds)
        $rect = New-Object System.Drawing.Rectangle(($e.Bounds.X + 5), $e.Bounds.Y, ($e.Bounds.Width - 8), $e.Bounds.Height)
        [System.Windows.Forms.TextRenderer]::DrawText($g, [string]$sender.Items[$e.Index], $sender.Font, $rect, $script:Theme.Text, [System.Windows.Forms.TextFormatFlags]::VerticalCenter -bor [System.Windows.Forms.TextFormatFlags]::Left -bor [System.Windows.Forms.TextFormatFlags]::NoPrefix)
    })
    [void]$cmbFilter.Items.AddRange([object[]]@('All Findings', 'Problems (CRITICAL/HIGH/MEDIUM)', 'CRITICAL & HIGH only', 'All except OK/SKIPPED', 'OK only'))
    $cmbFilter.SelectedIndex = 0
    $resTop.Controls.Add($cmbFilter)

    $lblResultCount = New-Object System.Windows.Forms.Label
    $lblResultCount.Text = 'Matches: 0 of 0'
    $lblResultCount.Location = New-Object System.Drawing.Point(316, 9)
    $lblResultCount.Size = New-Object System.Drawing.Size(160, 20)
    $lblResultCount.ForeColor = $script:Theme.TextMuted
    $resTop.Controls.Add($lblResultCount)

    $btnOpenReport = New-GuiButton 'Open Report' 116 28 'Secondary'
    $btnOpenReport.Location = New-Object System.Drawing.Point(560, 3)
    $btnOpenReport.Anchor = 'Top,Right'
    Set-ButtonEnabled $btnOpenReport $false 'Secondary'
    $resTop.Controls.Add($btnOpenReport)

    $btnOpenFolder = New-GuiButton 'Open Folder' 116 28 'Secondary'
    $btnOpenFolder.Location = New-Object System.Drawing.Point(684, 3)
    $btnOpenFolder.Anchor = 'Top,Right'
    Set-ButtonEnabled $btnOpenFolder $false 'Secondary'
    $resTop.Controls.Add($btnOpenFolder)

    $gridFindings = New-Object System.Windows.Forms.DataGridView
    $gridFindings.Dock = 'Fill'
    $gridFindings.AllowUserToAddRows = $false
    $gridFindings.AllowUserToDeleteRows = $false
    $gridFindings.ReadOnly = $true
    $gridFindings.RowHeadersVisible = $false
    $gridFindings.SelectionMode = 'FullRowSelect'
    $gridFindings.MultiSelect = $false
    $gridFindings.BackgroundColor = $script:Theme.BgPanel
    $gridFindings.GridColor = $script:Theme.Border
    $gridFindings.BorderStyle = 'None'
    $gridFindings.ColumnHeadersHeightSizeMode = 'AutoSize'
    $gridFindings.AutoSizeRowsMode = 'None'
    $gridFindings.RowTemplate.Height = 24
    $gridFindings.EnableHeadersVisualStyles = $false
    $gridFindings.ColumnHeadersDefaultCellStyle.BackColor = $script:Theme.BgCard
    $gridFindings.ColumnHeadersDefaultCellStyle.ForeColor = [System.Drawing.Color]::White
    $gridFindings.ColumnHeadersDefaultCellStyle.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
    $gridFindings.DefaultCellStyle.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $gridFindings.DefaultCellStyle.ForeColor = $script:Theme.Text
    $gridFindings.DefaultCellStyle.SelectionBackColor = $script:Theme.AccentDark
    $gridFindings.DefaultCellStyle.SelectionForeColor = [System.Drawing.Color]::White
    $gridFindings.Margin = New-Object System.Windows.Forms.Padding(4)
    $layoutRes.Controls.Add($gridFindings, 0, 1)

    $colSev = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $colSev.HeaderText = 'Severity'; $colSev.Width = 86; $colSev.SortMode = 'Automatic'
    $colCat = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $colCat.HeaderText = 'Category'; $colCat.Width = 118; $colCat.SortMode = 'Automatic'
    $colId = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $colId.HeaderText = 'ID'; $colId.Width = 136; $colId.SortMode = 'Automatic'
    $colTitle = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $colTitle.HeaderText = 'Title'; $colTitle.AutoSizeMode = 'Fill'; $colTitle.SortMode = 'Automatic'
    $gridFindings.Columns.AddRange([System.Windows.Forms.DataGridViewColumn[]]@($colSev, $colCat, $colId, $colTitle))

    $txtDetail = New-Object System.Windows.Forms.TextBox
    $txtDetail.Dock = 'Fill'
    $txtDetail.Multiline = $true
    $txtDetail.ReadOnly = $true
    $txtDetail.ScrollBars = 'Vertical'
    $txtDetail.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    $txtDetail.BackColor = $script:Theme.BgInput
    $txtDetail.ForeColor = $script:Theme.Text
    $txtDetail.BorderStyle = 'FixedSingle'
    $txtDetail.Margin = New-Object System.Windows.Forms.Padding(4)
    $txtDetail.Text = 'Details of the selected finding appear here ...'
    $layoutRes.Controls.Add($txtDetail, 0, 2)

    # ===================================================== TAB 2: Reparatur
    $tabRepair = New-Object System.Windows.Forms.TabPage
    $tabRepair.Text = '  Repair & Maintenance  '
    $tabRepair.BackColor = $script:Theme.BgDark
    $tabRepair.Padding = New-Object System.Windows.Forms.Padding(8)
    $tabs.TabPages.Add($tabRepair)

    $layoutRepair = New-Object System.Windows.Forms.TableLayoutPanel
    $layoutRepair.Dock = 'Fill'
    $layoutRepair.ColumnCount = 2
    $layoutRepair.RowCount = 1
    [void]$layoutRepair.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 55)))
    [void]$layoutRepair.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 45)))
    [void]$layoutRepair.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    $tabRepair.Controls.Add($layoutRepair)

    $pnlActions = New-Object System.Windows.Forms.FlowLayoutPanel
    $pnlActions.Dock = 'Fill'
    $pnlActions.AutoScroll = $true
    $pnlActions.FlowDirection = 'TopDown'
    $pnlActions.WrapContents = $false
    $pnlActions.Padding = New-Object System.Windows.Forms.Padding(2)
    $layoutRepair.Controls.Add($pnlActions, 0, 0)

    $lblRepairHint = New-Object System.Windows.Forms.Label
    $lblRepairHint.Text = 'Start tools (administrator rights required). Every action is confirmed first, output appears on the right.'
    $lblRepairHint.Size = New-Object System.Drawing.Size(600, 34)
    $lblRepairHint.ForeColor = $script:Theme.TextMuted
    $pnlActions.Controls.Add($lblRepairHint)

    $currentGroup = ''
    foreach ($a in (Get-RepairActionList)) {
        if ($a.Group -ne $currentGroup) {
            $currentGroup = $a.Group
            $lblGroup = New-Object System.Windows.Forms.Label
            $lblGroup.Text = $currentGroup
            $lblGroup.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 10.5)
            $lblGroup.ForeColor = $script:Theme.AccentSoft
            $lblGroup.Size = New-Object System.Drawing.Size(600, 30)
            $lblGroup.TextAlign = [System.Drawing.ContentAlignment]::BottomLeft
            $lblGroup.Margin = New-Object System.Windows.Forms.Padding(4, 12, 4, 2)
            $pnlActions.Controls.Add($lblGroup)
        }

        $card = New-Object System.Windows.Forms.Panel
        $card.Size = New-Object System.Drawing.Size(600, 86)
        $card.BackColor = $script:Theme.BgCard
        $card.BorderStyle = 'FixedSingle'
        $card.Margin = New-Object System.Windows.Forms.Padding(4, 4, 4, 2)

        $lblName = New-Object System.Windows.Forms.Label
        $lblName.Text = $a.Name
        $lblName.UseMnemonic = $false
        $lblName.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9.5)
        $lblName.Location = New-Object System.Drawing.Point(12, 10)
        $lblName.Size = New-Object System.Drawing.Size(460, 20)
        $lblName.ForeColor = $script:Theme.Text
        $card.Controls.Add($lblName)

        $lblDesc = New-Object System.Windows.Forms.Label
        $lblDesc.Text = $a.Desc
        $lblDesc.UseMnemonic = $false
        $lblDesc.Location = New-Object System.Drawing.Point(12, 32)
        $lblDesc.Size = New-Object System.Drawing.Size(460, 44)
        $lblDesc.ForeColor = $script:Theme.TextMuted
        $lblDesc.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
        $card.Controls.Add($lblDesc)

        $btn = New-GuiButton 'Run' 104 32 'Secondary'
        $btn.Location = New-Object System.Drawing.Point(484, 27)
        $btn.Tag = $a
        $btn.Add_Click({
            param($sender, $e)
            $action = $sender.Tag
            $msg = ("Do you want to run the following action?`n`n{0}`n`n{1}" -f $action.Name, $action.Desc)
            if ($action.NeedsReboot) { $msg += "`n`nNOTE: A restart is required afterwards." }
            if (-not (Confirm-LuxDialog -Message $msg -Caption $action.Name)) { return }

            $g = $script:GuiState.Controls
            $g.tabs.SelectedIndex = 1
            $g.txtRepairOutput.Clear()
            $g.progRepair.Style = 'Marquee'
            Set-ButtonEnabled $g.btnRepairStop $true 'Danger'
            $g.statusLabel.Text = ("Running: {0}" -f $action.Name)
            Add-GuiLog $g.txtRepairOutput ("=== {0} ===" -f $action.Name) 'DeepSkyBlue'

            $cmdText = ("& {{`r`n$($action.Script)`r`n}} *>&1 | ForEach-Object {{ `"$_`" }}")
            Start-GuiEncodedCommand -Command $cmdText -OemOutput -OnOutput {
                param($line, $stream)
                $g = $script:GuiState.Controls
                Add-GuiLog $g.txtRepairOutput $line $(if ($stream -eq 'err') { 'Salmon' } else { 'WhiteSmoke' })
            } -OnCompleted {
                param($code)
                $g = $script:GuiState.Controls
                $g.progRepair.Style = 'Continuous'
                $g.progRepair.Value = 100
                Set-ButtonEnabled $g.btnRepairStop $false 'Danger'
                $g.statusLabel.Text = ("Done (exit code {0})" -f $code)
                Add-GuiLog $g.txtRepairOutput ("--- Operation finished (exit code {0}) ---" -f $code) 'Khaki'
            }
        })
        $card.Controls.Add($btn)
        $pnlActions.Controls.Add($card)
    }

    # Rechte Seite der Reparatur
    $layoutRepairRight = New-Object System.Windows.Forms.TableLayoutPanel
    $layoutRepairRight.Dock = 'Fill'
    $layoutRepairRight.ColumnCount = 1
    $layoutRepairRight.RowCount = 3
    [void]$layoutRepairRight.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 22)))
    [void]$layoutRepairRight.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    [void]$layoutRepairRight.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Absolute, 44)))
    $layoutRepairRight.Padding = New-Object System.Windows.Forms.Padding(6, 0, 0, 0)
    $layoutRepair.Controls.Add($layoutRepairRight, 1, 0)

    $progRepair = New-Object System.Windows.Forms.ProgressBar
    $progRepair.Dock = 'Fill'
    $progRepair.Style = 'Continuous'
    $progRepair.Margin = New-Object System.Windows.Forms.Padding(0, 2, 0, 4)
    Enable-DarkProgressBar $progRepair
    $layoutRepairRight.Controls.Add($progRepair, 0, 0)

    $txtRepairOutput = New-Object System.Windows.Forms.RichTextBox
    $txtRepairOutput.Dock = 'Fill'
    $txtRepairOutput.ReadOnly = $true
    $txtRepairOutput.Font = New-Object System.Drawing.Font('Consolas', 9.5)
    $txtRepairOutput.BackColor = $script:Theme.BgInput
    $txtRepairOutput.ForeColor = $script:Theme.Text
    $txtRepairOutput.BorderStyle = 'None'
    $layoutRepairRight.Controls.Add($txtRepairOutput, 0, 1)

    $pnlRepairBtns = New-Object System.Windows.Forms.FlowLayoutPanel
    $pnlRepairBtns.Dock = 'Fill'
    $pnlRepairBtns.FlowDirection = 'LeftToRight'
    $pnlRepairBtns.WrapContents = $false
    $layoutRepairRight.Controls.Add($pnlRepairBtns, 0, 2)

    $btnRepairStop = New-GuiButton 'Cancel Operation' 150 30 'Danger'
    Set-ButtonEnabled $btnRepairStop $false 'Danger'
    $btnRepairStop.Add_Click({
        param($sender, $e)
        if ($sender.Tag -eq 'off') { return }
        Stop-GuiProcess
    })
    $pnlRepairBtns.Controls.Add($btnRepairStop)

    $btnRepairSave = New-GuiButton 'Save Output ...' 160 30 'Secondary'
    $btnRepairSave.Add_Click({
        param($sender, $e)
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Filter = 'Text files (*.txt)|*.txt'
        $dlg.FileName = ("LuxLens_Repair_{0}.txt" -f (Get-Date).ToString('yyyyMMdd_HHmmss'))
        if ($dlg.ShowDialog() -eq 'OK') {
            Set-Content -LiteralPath $dlg.FileName -Value $script:GuiState.Controls.txtRepairOutput.Text -Encoding UTF8
            $script:GuiState.Controls.statusLabel.Text = ("Output saved: {0}" -f $dlg.FileName)
        }
    })
    $pnlRepairBtns.Controls.Add($btnRepairSave)

    $btnRepairClear = New-GuiButton 'Clear Output' 130 30 'Secondary'
    $btnRepairClear.Add_Click({ param($sender, $e) $script:GuiState.Controls.txtRepairOutput.Clear() })
    $pnlRepairBtns.Controls.Add($btnRepairClear)

    # ===================================================== TAB 3: Performance
    $tabPerf = New-Object System.Windows.Forms.TabPage
    $tabPerf.Text = '  Performance  '
    $tabPerf.BackColor = $script:Theme.BgDark
    $tabPerf.Padding = New-Object System.Windows.Forms.Padding(8)
    $tabs.TabPages.Add($tabPerf)

    $layoutPerf = New-Object System.Windows.Forms.TableLayoutPanel
    $layoutPerf.Dock = 'Fill'
    $layoutPerf.ColumnCount = 2
    $layoutPerf.RowCount = 1
    [void]$layoutPerf.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 45)))
    [void]$layoutPerf.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 55)))
    [void]$layoutPerf.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
    $tabPerf.Controls.Add($layoutPerf)

    # Linke Spalte: aktueller Zustand + Aktivitaetsprotokoll
    $pnlPerfLeft = New-Object System.Windows.Forms.TableLayoutPanel
    $pnlPerfLeft.Dock = 'Fill'
    $pnlPerfLeft.ColumnCount = 1
    $pnlPerfLeft.RowCount = 2
    [void]$pnlPerfLeft.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 56)))
    [void]$pnlPerfLeft.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 44)))
    $layoutPerf.Controls.Add($pnlPerfLeft, 0, 0)

    $grpPerfState = New-Object System.Windows.Forms.GroupBox
    $grpPerfState.Text = '  Current State  '
    $grpPerfState.Dock = 'Fill'
    $grpPerfState.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
    $grpPerfState.ForeColor = $script:Theme.TextDim
    $grpPerfState.Margin = New-Object System.Windows.Forms.Padding(0, 2, 6, 2)
    $pnlPerfLeft.Controls.Add($grpPerfState, 0, 0)

    $perfList = New-Object System.Windows.Forms.ListView
    $perfList.Dock = 'Fill'
    $perfList.View = 'Details'
    $perfList.FullRowSelect = $true
    $perfList.GridLines = $true
    $perfList.BorderStyle = 'FixedSingle'
    $perfList.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    [void]$perfList.Columns.Add('Setting', 215)
    [void]$perfList.Columns.Add('Current Value', 255)
    Enable-DarkListView $perfList
    $grpPerfState.Controls.Add($perfList)

    $pnlPerfBottom = New-Object System.Windows.Forms.FlowLayoutPanel
    $pnlPerfBottom.Dock = 'Bottom'
    $pnlPerfBottom.Height = 42
    $pnlPerfBottom.Padding = New-Object System.Windows.Forms.Padding(2, 7, 2, 2)
    $pnlPerfBottom.WrapContents = $false
    $grpPerfState.Controls.Add($pnlPerfBottom)

    $btnPerfRefresh = New-GuiButton 'Refresh' 130 28 'Secondary'
    $pnlPerfBottom.Controls.Add($btnPerfRefresh)

    $lblPerfHint = New-Object System.Windows.Forms.Label
    $lblPerfHint.Text = 'Some changes only take effect after a restart.'
    $lblPerfHint.Size = New-Object System.Drawing.Size(300, 26)
    $lblPerfHint.ForeColor = $script:Theme.TextMuted
    $pnlPerfBottom.Controls.Add($lblPerfHint)

    # Aktivitaetsprotokoll: hier sieht der User auf einen Blick, was passiert ist
    $grpPerfLog = New-Object System.Windows.Forms.GroupBox
    $grpPerfLog.Text = '  Activity Log  '
    $grpPerfLog.Dock = 'Fill'
    $grpPerfLog.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
    $grpPerfLog.ForeColor = $script:Theme.TextDim
    $grpPerfLog.Margin = New-Object System.Windows.Forms.Padding(0, 2, 6, 2)
    $pnlPerfLeft.Controls.Add($grpPerfLog, 0, 1)

    $txtPerfLog = New-Object System.Windows.Forms.TextBox
    $txtPerfLog.Multiline = $true
    $txtPerfLog.ReadOnly = $true
    $txtPerfLog.ScrollBars = 'Vertical'
    $txtPerfLog.Dock = 'Fill'
    $txtPerfLog.BackColor = $script:Theme.BgInput
    $txtPerfLog.ForeColor = $script:Theme.Text
    $txtPerfLog.BorderStyle = 'FixedSingle'
    $txtPerfLog.Font = New-Object System.Drawing.Font('Consolas', 9)
    $grpPerfLog.Controls.Add($txtPerfLog)

    $pnlPerfLogBottom = New-Object System.Windows.Forms.FlowLayoutPanel
    $pnlPerfLogBottom.Dock = 'Bottom'
    $pnlPerfLogBottom.Height = 38
    $pnlPerfLogBottom.Padding = New-Object System.Windows.Forms.Padding(2, 5, 2, 2)
    $pnlPerfLogBottom.WrapContents = $false
    $grpPerfLog.Controls.Add($pnlPerfLogBottom)

    $btnPerfLogClear = New-GuiButton 'Clear Log' 110 26 'Secondary'
    $btnPerfLogClear.Add_Click({ param($sender, $e) $script:GuiState.Controls.txtPerfLog.Clear() })
    $pnlPerfLogBottom.Controls.Add($btnPerfLogClear)

    $lblPerfLogHint = New-Object System.Windows.Forms.Label
    $lblPerfLogHint.Text = 'Every action is logged here with time and result.'
    $lblPerfLogHint.Size = New-Object System.Drawing.Size(320, 24)
    $lblPerfLogHint.ForeColor = $script:Theme.TextMuted
    $pnlPerfLogBottom.Controls.Add($lblPerfLogHint)

    # Rechte Seite: Settings-Karten
    $pnlPerfActions = New-Object System.Windows.Forms.FlowLayoutPanel
    $pnlPerfActions.Dock = 'Fill'
    $pnlPerfActions.AutoScroll = $true
    $pnlPerfActions.FlowDirection = 'TopDown'
    $pnlPerfActions.WrapContents = $false
    $pnlPerfActions.Padding = New-Object System.Windows.Forms.Padding(2)
    $pnlPerfActions.Margin = New-Object System.Windows.Forms.Padding(4, 2, 0, 2)
    $layoutPerf.Controls.Add($pnlPerfActions, 1, 0)

    $lblPerfTop = New-Object System.Windows.Forms.Label
    $lblPerfTop.Text = 'Apply settings with one click - every change is confirmed first.'
    $lblPerfTop.Size = New-Object System.Drawing.Size(620, 30)
    $lblPerfTop.ForeColor = $script:Theme.TextMuted
    $pnlPerfActions.Controls.Add($lblPerfTop)

    # Statusleiste: zeigt auf einen Blick, was gerade passiert
    $cardStatus = New-Object System.Windows.Forms.Panel
    $cardStatus.Size = New-Object System.Drawing.Size(620, 36)
    $cardStatus.BackColor = $script:Theme.BgCard
    $cardStatus.BorderStyle = 'FixedSingle'
    $cardStatus.Margin = New-Object System.Windows.Forms.Padding(4, 2, 4, 2)
    $lblPerfDot = New-Object System.Windows.Forms.Label
    $lblPerfDot.Text = [string][char]0x25CF
    $lblPerfDot.UseMnemonic = $false
    $lblPerfDot.Font = New-Object System.Drawing.Font('Segoe UI', 13)
    $lblPerfDot.Location = New-Object System.Drawing.Point(12, 3)
    $lblPerfDot.Size = New-Object System.Drawing.Size(24, 28)
    $lblPerfDot.ForeColor = [System.Drawing.Color]::FromArgb(105, 219, 124)
    $cardStatus.Controls.Add($lblPerfDot)
    $lblPerfStatus = New-Object System.Windows.Forms.Label
    $lblPerfStatus.Text = 'Ready - every action is confirmed first and logged on the left.'
    $lblPerfStatus.UseMnemonic = $false
    $lblPerfStatus.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9)
    $lblPerfStatus.Location = New-Object System.Drawing.Point(38, 8)
    $lblPerfStatus.Size = New-Object System.Drawing.Size(568, 20)
    $lblPerfStatus.ForeColor = $script:Theme.TextDim
    $cardStatus.Controls.Add($lblPerfStatus)
    $pnlPerfActions.Controls.Add($cardStatus)

    # Alle Aktionsbuttons merken (fuer den Sperr-Zustand waehrend einer Aktion)
    $script:GuiState.PerfActionButtons = New-Object System.Collections.ArrayList

    # ---- Live utilization monitor
    $cardMon = New-Object System.Windows.Forms.Panel
    $cardMon.Size = New-Object System.Drawing.Size(620, 118)
    $cardMon.BackColor = [System.Drawing.Color]::FromArgb(46, 39, 69)
    $cardMon.BorderStyle = 'FixedSingle'
    $cardMon.Margin = New-Object System.Windows.Forms.Padding(4, 4, 4, 2)
    $lblMon = New-Object System.Windows.Forms.Label
    $lblMon.Text = 'Live Utilization'
    $lblMon.UseMnemonic = $false
    $lblMon.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 10)
    $lblMon.Location = New-Object System.Drawing.Point(12, 7)
    $lblMon.Size = New-Object System.Drawing.Size(200, 20)
    $lblMon.ForeColor = $script:Theme.AccentSoft
    $cardMon.Controls.Add($lblMon)
    $monitorBars = @{}
    $metrics = @(
        @{ K = 'Cpu';    N = 'CPU';        Y = 32; C = $script:Theme.Accent },
        @{ K = 'Ram';    N = 'RAM';        Y = 53; C = [System.Drawing.Color]::FromArgb(105, 219, 124) },
        @{ K = 'Queue';  N = 'Disk queue'; Y = 74; C = [System.Drawing.Color]::FromArgb(255, 169, 77) },
        @{ K = 'NetKBs'; N = 'Network';    Y = 95; C = [System.Drawing.Color]::FromArgb(116, 192, 252) }
    )
    foreach ($m in $metrics) {
        $lbl = New-Object System.Windows.Forms.Label
        $lbl.Text = $m.N
        $lbl.Location = New-Object System.Drawing.Point(14, $m.Y)
        $lbl.Size = New-Object System.Drawing.Size(92, 16)
        $lbl.ForeColor = $script:Theme.TextDim
        $lbl.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
        $cardMon.Controls.Add($lbl)
        $track = New-Object System.Windows.Forms.Panel
        $track.Location = New-Object System.Drawing.Point(112, ($m.Y + 2))
        $track.Size = New-Object System.Drawing.Size(378, 12)
        $track.BackColor = $script:Theme.BgInput
        $cardMon.Controls.Add($track)
        $fill = New-Object System.Windows.Forms.Panel
        $fill.Location = New-Object System.Drawing.Point(0, 0)
        $fill.Size = New-Object System.Drawing.Size(0, 12)
        $fill.BackColor = $m.C
        $track.Controls.Add($fill)
        $val = New-Object System.Windows.Forms.Label
        $val.Text = '-'
        $val.Location = New-Object System.Drawing.Point(500, $m.Y)
        $val.Size = New-Object System.Drawing.Size(104, 16)
        $val.ForeColor = $script:Theme.Text
        $val.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
        $cardMon.Controls.Add($val)
        $monitorBars[$m.K] = @{ Fill = $fill; Value = $val; Track = $track; Max = $(if ($m.K -eq 'Queue') { 4 } else { 100 }) }
    }
    $pnlPerfActions.Controls.Add($cardMon)

    $perfCards = @(
        @{ Title = 'Backup & Restore'; Desc = 'A backup is created automatically before every change. Backups are stored in "Backups\Performance" next to the app and can be restored at any time.'
           Actions = @(
            @{ Key = 'Backup'; Value = ''; Text = 'Create Backup' },
            @{ Key = 'RestoreLast'; Value = ''; Text = 'Restore' },
            @{ Key = 'OpenBackups'; Value = ''; Text = 'Open Backups' }) }
        @{ Title = 'Power Plan'; Desc = 'A high performance plan prevents CPU throttling - recommended for servers, RDS hosts and databases.'
           Actions = @(
            @{ Key = 'PowerPlan'; Value = 'Balanced'; Text = 'Balanced' },
            @{ Key = 'PowerPlan'; Value = 'High'; Text = 'High Performance' },
            @{ Key = 'PowerPlan'; Value = 'Ultimate'; Text = 'Ultimate' }) }
        @{ Title = 'Visual Effects'; Desc = 'Disabling visual effects (animations, shadows, thumbnails) saves CPU time and memory.'
           Actions = @(
            @{ Key = 'VisualFx'; Value = 'Performance'; Text = 'For Performance' },
            @{ Key = 'VisualFx'; Value = 'Appearance'; Text = 'For Appearance' }) }
        @{ Title = 'Processor Scheduling'; Desc = 'Determines whether foreground applications or background services get more CPU time.'
           Actions = @(
            @{ Key = 'Priority'; Value = 'Programs'; Text = 'Programs' },
            @{ Key = 'Priority'; Value = 'Background'; Text = 'Background' }) }
        @{ Title = 'Virtual Memory (Pagefile)'; Desc = 'Automatic management by Windows is the most stable option for most systems.'
           Actions = @(
            @{ Key = 'PagefileAuto'; Value = 'On'; Text = 'Automatic' },
            @{ Key = 'PagefileAuto'; Value = 'Off'; Text = 'Manual' }) }
        @{ Title = 'Hibernation'; Desc = 'Disabling it removes hiberfil.sys and often frees several GB on system drives.'
           Actions = @(
            @{ Key = 'Hibernation'; Value = 'Off'; Text = 'Disable' },
            @{ Key = 'Hibernation'; Value = 'On'; Text = 'Enable' }) }
        @{ Title = 'Fast Startup'; Desc = 'A state is saved at shutdown - usually unwanted on servers (prolongs shutdown/startup).'
           Actions = @(
            @{ Key = 'FastStartup'; Value = 'Off'; Text = 'Disable' },
            @{ Key = 'FastStartup'; Value = 'On'; Text = 'Enable' }) }
        @{ Title = 'SysMain (Superfetch)'; Desc = 'Preloads frequently used files. Useless on SSD servers - disabling saves I/O.'
           Actions = @(
            @{ Key = 'SysMain'; Value = 'Off'; Text = 'Stop' },
            @{ Key = 'SysMain'; Value = 'On'; Text = 'Start' }) }
        @{ Title = 'Windows Search (Indexer)'; Desc = 'Full-text indexing. On file servers with lots of data often the biggest performance drain.'
           Actions = @(
            @{ Key = 'WindowsSearch'; Value = 'Off'; Text = 'Stop' },
            @{ Key = 'WindowsSearch'; Value = 'On'; Text = 'Start' }) }
        @{ Title = 'TCP Auto-Tuning'; Desc = 'Reset receive window auto-tuning to default (helps with throttled network performance).'
           Actions = @(
            @{ Key = 'TcpTuning'; Value = 'Normal'; Text = 'Set to Normal' }) }
        @{ Title = 'SSD / Storage Optimization'; Desc = 'TRIM/optimization for all fixed drives - keeps SSDs fast and extends their lifetime.'
           Actions = @(
            @{ Key = 'SsdTrim'; Value = ''; Text = 'Optimize Drives' }) }
        @{ Title = 'NTFS Tweaks'; Desc = 'Disables 8.3 short names and last access timestamps - less file system overhead.'
           Actions = @(
            @{ Key = 'NtfsTweaks'; Value = ''; Text = 'Apply' }) }
        @{ Title = 'Unnecessary Services'; Desc = 'Stops a safe list of rarely needed services (Fax, Maps, Xbox services and more).'
           Actions = @(
            @{ Key = 'SafeServices'; Value = ''; Text = 'Stop Services' }) }
        @{ Title = 'Unnecessary Scheduled Tasks'; Desc = 'Disables telemetry/maintenance tasks that cost CPU and I/O in the background.'
           Actions = @(
            @{ Key = 'SafeTasks'; Value = ''; Text = 'Disable Tasks' }) }
        @{ Title = 'Power Fine-Tuning'; Desc = 'CPU minimum state 100%, core parking off, PCIe power saving off, USB suspend off.'
           Actions = @(
            @{ Key = 'PowerTuning'; Value = ''; Text = 'Apply Tuning' }) }
        @{ Title = 'Session Tuning'; Desc = 'Disables logon animation, background apps and Windows tips - faster logons (ideal for RDS hosts).'
           Actions = @(
            @{ Key = 'SessionTuning'; Value = ''; Text = 'Apply' }) }
        @{ Title = 'Server Profiles (one-click)'; Desc = 'Curated setting bundles per server role - each applies many settings at once (backup is created first).'
           Actions = @(
            @{ Key = 'Profile'; Value = 'FileServer'; Text = 'File Server' },
            @{ Key = 'Profile'; Value = 'RdsHost'; Text = 'RDS Host' },
            @{ Key = 'Profile'; Value = 'SqlServer'; Text = 'SQL Server' },
            @{ Key = 'Profile'; Value = 'SapHost'; Text = 'SAP Host' },
            @{ Key = 'Profile'; Value = 'DomainController'; Text = 'Domain Ctrl' }) }
        @{ Title = 'Package: Recommended Settings'; Desc = 'High performance plan + performance visuals + programs favored + hibernation off - in one step.'
           Actions = @(
            @{ Key = 'Recommended'; Value = ''; Text = 'Apply Package' }) }
    )

    foreach ($cardDef in $perfCards) {
        $isPackage = ($cardDef.Title -like 'Package:*')
        $card = New-Object System.Windows.Forms.Panel
        $card.Size = New-Object System.Drawing.Size(620, 104)
        $card.BorderStyle = 'FixedSingle'
        $card.Margin = New-Object System.Windows.Forms.Padding(4, 4, 4, 2)
        if ($isPackage) {
            $card.BackColor = [System.Drawing.Color]::FromArgb(46, 39, 69)
        } else {
            $card.BackColor = $script:Theme.BgCard
        }

        $lblTitle = New-Object System.Windows.Forms.Label
        $lblTitle.Text = $cardDef.Title
        $lblTitle.UseMnemonic = $false
        $lblTitle.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 10)
        $lblTitle.Location = New-Object System.Drawing.Point(12, 10)
        $lblTitle.Size = New-Object System.Drawing.Size(590, 20)
        $lblTitle.ForeColor = if ($isPackage) { $script:Theme.AccentSoft } else { $script:Theme.Text }
        $card.Controls.Add($lblTitle)

        $lblDesc = New-Object System.Windows.Forms.Label
        $lblDesc.Text = $cardDef.Desc
        $lblDesc.UseMnemonic = $false
        $lblDesc.Location = New-Object System.Drawing.Point(12, 34)
        $lblDesc.Size = New-Object System.Drawing.Size(590, 30)
        $lblDesc.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
        $lblDesc.ForeColor = if ($isPackage) { $script:Theme.TextDim } else { $script:Theme.TextMuted }
        $card.Controls.Add($lblDesc)

        # Buttons rechts unten anordnen
        $btnWidths = @()
        foreach ($a in $cardDef.Actions) { $btnWidths += [Math]::Max(110, ($a.Text.Length * 7 + 24)) }
        $totalW = ($btnWidths | Measure-Object -Sum).Sum + (6 * ($cardDef.Actions.Count - 1))
        $x = 620 - $totalW - 14
        $i = 0
        foreach ($a in $cardDef.Actions) {
            $btn = New-GuiButton $a.Text $btnWidths[$i] 30 $(if ($isPackage) { 'Primary' } else { 'Secondary' })
            $btn.Location = New-Object System.Drawing.Point($x, 66)
            $btn.Tag = @{ Key = $a.Key; Value = $a.Value; Text = $a.Text; Desc = $cardDef.Desc; Card = $cardDef.Title }
            $btn.Add_Click({
                param($sender, $e)
                $act = $sender.Tag
                $g = $script:GuiState.Controls

                # --- Backup-spezifische Aktionen ---
                switch ($act.Key) {
                    'OpenBackups' {
                        if (-not (Test-Path -LiteralPath $script:GuiState.PerfBackupRoot)) {
                            New-Item -ItemType Directory -Path $script:GuiState.PerfBackupRoot -Force | Out-Null
                        }
                        explorer.exe $script:GuiState.PerfBackupRoot
                        Add-PerfActivity ("Backup folder opened: {0}" -f $script:GuiState.PerfBackupRoot) 'Info'
                        return
                    }
                    'Backup' {
                        Set-PerfBusy $true 'Creating a settings backup ...'
                        try {
                            $dir = New-PerformanceBackup -BackupRoot $script:GuiState.PerfBackupRoot -Reason 'manual'
                            Add-PerfActivity ("Backup created: {0}" -f $dir) 'Ok'
                            $g.statusLabel.Text = ("Performance backup created: {0}" -f $dir)
                        } catch {
                            Add-PerfActivity ("Backup failed: {0}" -f $_.Exception.Message) 'Error'
                            [System.Windows.Forms.MessageBox]::Show(("Backup failed: {0}" -f $_.Exception.Message), 'Performance', 'OK', 'Error') | Out-Null
                        }
                        Set-PerfBusy $false
                        return
                    }
                    'RestoreLast' {
                        $latest = Get-ChildItem -Path $script:GuiState.PerfBackupRoot -Directory -Filter 'Backup_*' -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
                        if (-not $latest) {
                            Add-PerfActivity 'Restore: no performance backup exists yet.' 'Warn'
                            [System.Windows.Forms.MessageBox]::Show('No performance backup exists yet.', 'Performance', 'OK', 'Information') | Out-Null
                            return
                        }
                        if (-not (Confirm-LuxDialog -Message ("Do you want to restore the settings from the following backup?`n`n{0}`n`ncreated: {1}" -f $latest.FullName, $latest.CreationTime.ToString('yyyy-MM-dd HH:mm:ss')) -Caption 'Performance')) {
                            Add-PerfActivity 'Restore cancelled by user.' 'Info'
                            return
                        }
                        Set-PerfBusy $true ("Restoring backup from {0} ..." -f $latest.CreationTime.ToString('yyyy-MM-dd HH:mm'))
                        try {
                            $log = Restore-PerformanceBackup -BackupDir $latest.FullName
                            Add-PerfActivity ("Restore finished: {0}" -f (($log -replace "`r?`n", ' | '))) 'Ok'
                            $g.statusLabel.Text = 'Performance settings restored.'
                        } catch {
                            Add-PerfActivity ("Restore failed: {0}" -f $_.Exception.Message) 'Error'
                            [System.Windows.Forms.MessageBox]::Show(("Restore failed: {0}" -f $_.Exception.Message), 'Performance', 'OK', 'Error') | Out-Null
                            $g.statusLabel.Text = 'Restore failed'
                        }
                        Set-PerfBusy $false
                        Update-PerformanceState
                        return
                    }
                }

                # --- Normale Settingsaenderung: bestaetigen, automatisch sichern, anwenden ---
                $msg = ("Do you want to apply the following setting?`n`n{0}: {1}`n`n{2}`n`nA backup is created automatically before the change." -f $act.Card, $act.Text, $act.Desc)
                if (-not (Confirm-LuxDialog -Message $msg -Caption 'Performance')) {
                    Add-PerfActivity ("Cancelled by user: {0} -> {1}" -f $act.Card, $act.Text) 'Info'
                    return
                }

                Set-PerfBusy $true ("Running: {0} -> {1} ..." -f $act.Card, $act.Text)
                $g.statusLabel.Text = ("Setting: {0} -> {1}" -f $act.Card, $act.Text)
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                try {
                    $autoDir = New-PerformanceBackup -BackupRoot $script:GuiState.PerfBackupRoot -Reason ("automatisch vor: " + $act.Card) -Quiet
                    Add-PerfActivity ("Automatic backup before the change: {0}" -f $autoDir) 'Info'
                } catch {
                    Add-PerfActivity 'Automatic backup could not be created (continuing without it).' 'Warn'
                }

                try {
                    $result = Invoke-PerformanceAction -Key $act.Key -Value $act.Value
                    $sw.Stop()
                    Add-PerfActivity ("Done ({0:N1} s): {1} -> {2} - {3}" -f $sw.Elapsed.TotalSeconds, $act.Card, $act.Text, (($result -replace "`r?`n", ' | '))) 'Ok'
                    $g.statusLabel.Text = ("Applied: {0} -> {1}" -f $act.Card, $act.Text)
                } catch {
                    $sw.Stop()
                    Add-PerfActivity ("Failed ({0:N1} s): {1} -> {2} - {3}" -f $sw.Elapsed.TotalSeconds, $act.Card, $act.Text, $_.Exception.Message) 'Error'
                    [System.Windows.Forms.MessageBox]::Show(("Error: {0}" -f $_.Exception.Message), 'Performance', 'OK', 'Error') | Out-Null
                    $g.statusLabel.Text = 'Performance change failed'
                }
                Set-PerfBusy $false
                Update-PerformanceState
            })
            $card.Controls.Add($btn)
            [void]$script:GuiState.PerfActionButtons.Add($btn)
            $x += ($btnWidths[$i] + 6)
            $i++
        }
        $pnlPerfActions.Controls.Add($card)
    }

    # ---- Live-Monitor-Timer (aktiv nur im Performance-Reiter)
    $monitorTimer = New-Object System.Windows.Forms.Timer
    $monitorTimer.Interval = 1000
    $monitorTimer.Add_Tick({
        param($sender, $e)
        $g = $script:GuiState.Controls
        if (-not $g.monitorBars) { return }
        $u = Get-LiveSnapshot
        if (-not $u) { return }
        foreach ($k in $g.monitorBars.Keys) {
            $b = $g.monitorBars[$k]
            $pct = [math]::Min(100, ([double]$u[$k] / $b.Max * 100))
            $b.Fill.Width = [int]($b.Track.Width * $pct / 100)
            switch ($k) {
                'Cpu'    { $b.Value.Text = ("{0} %" -f $u.Cpu) }
                'Ram'    { $b.Value.Text = ("{0} %" -f $u.Ram) }
                'Queue'  { $b.Value.Text = ("{0}" -f $u.Queue) }
                'NetKBs' { $b.Value.Text = ("{0} KB/s" -f $u.NetKBs) }
            }
        }
    })
    $script:GuiState.Controls.monitorBars = $monitorBars
    $script:GuiState.Controls.monitorTimer = $monitorTimer

    # ===================================================== TAB 4: Berichte
    $tabFiles = New-Object System.Windows.Forms.TabPage
    $tabFiles.Text = '  Reports & Raw Data  '
    $tabFiles.BackColor = $script:Theme.BgDark
    $tabFiles.Padding = New-Object System.Windows.Forms.Padding(8)
    $tabs.TabPages.Add($tabFiles)

    $listFiles = New-Object System.Windows.Forms.ListView
    $listFiles.Dock = 'Fill'
    $listFiles.View = 'Details'
    $listFiles.FullRowSelect = $true
    $listFiles.GridLines = $true
    $listFiles.BorderStyle = 'FixedSingle'
    $listFiles.Font = New-Object System.Drawing.Font('Segoe UI', 9)
    [void]$listFiles.Columns.Add('Datei', 320)
    [void]$listFiles.Columns.Add('Category', 140)
    [void]$listFiles.Columns.Add('Size', 110)
    [void]$listFiles.Columns.Add('Pfad', 560)
    Enable-DarkListView $listFiles
    $listFiles.Add_DoubleClick({
        param($sender, $e)
        if ($sender.SelectedItems.Count -gt 0) {
            $p = $sender.SelectedItems[0].Tag
            if ($p -and (Test-Path -LiteralPath $p)) { Invoke-Item -Path $p }
        }
    })
    # WICHTIG: Fill-Control zuerst, dann die Rand-Controls (Dock-Reihenfolge)
    $tabFiles.Controls.Add($listFiles)

    $pnlFileTop = New-Object System.Windows.Forms.FlowLayoutPanel
    $pnlFileTop.Dock = 'Top'
    $pnlFileTop.Height = 48
    $pnlFileTop.Padding = New-Object System.Windows.Forms.Padding(2, 8, 2, 4)
    $pnlFileTop.WrapContents = $false
    $tabFiles.Controls.Add($pnlFileTop)

    $btnOpenReport2 = New-GuiButton 'Open Report' 130 32 'Primary'
    $btnOpenReport2.Add_Click({
        param($sender, $e)
        if ($script:GuiState.Result -and $script:GuiState.Result.ReportPath) { Invoke-Item -Path $script:GuiState.Result.ReportPath }
    })
    $pnlFileTop.Controls.Add($btnOpenReport2)

    $btnOpenAi = New-GuiButton 'Open AI Log' 130 32 'Secondary'
    $btnOpenAi.Add_Click({
        param($sender, $e)
        if ($script:GuiState.Result -and $script:GuiState.Result.AiLogPath) { Invoke-Item -Path $script:GuiState.Result.AiLogPath }
    })
    $pnlFileTop.Controls.Add($btnOpenAi)

    $btnOpenFolder2 = New-GuiButton 'Open Folder' 130 32 'Secondary'
    $btnOpenFolder2.Add_Click({
        param($sender, $e)
        if ($script:GuiState.Result -and $script:GuiState.Result.OutDir) { explorer.exe $script:GuiState.Result.OutDir }
    })
    $pnlFileTop.Controls.Add($btnOpenFolder2)

    $btnZip = New-GuiButton 'Create ZIP' 130 32 'Secondary'
    $btnZip.Add_Click({
        param($sender, $e)
        $r = $script:GuiState.Result
        if (-not $r) { return }
        $zipPath = Join-Path (Split-Path $r.OutDir -Parent) ("{0}_Bericht.zip" -f (Split-Path $r.OutDir -Leaf))
        try {
            Compress-Archive -Path (Join-Path $r.OutDir '*') -DestinationPath $zipPath -Force
            $script:GuiState.Controls.statusLabel.Text = ("ZIP created: {0}" -f $zipPath)
            [System.Windows.Forms.MessageBox]::Show(("ZIP created:`n{0}" -f $zipPath), 'ZIP', 'OK', 'Information') | Out-Null
        } catch {
            [System.Windows.Forms.MessageBox]::Show(("ZIP failed: {0}" -f $_.Exception.Message), 'Error', 'OK', 'Error') | Out-Null
        }
    })
    $pnlFileTop.Controls.Add($btnZip)

    $btnCsv = New-GuiButton 'Export Results as CSV' 150 32 'Secondary'
    $btnCsv.Add_Click({
        param($sender, $e)
        if (@($script:GuiState.AllFindings).Count -eq 0) { return }
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Filter = 'CSV files (*.csv)|*.csv'
        $dlg.FileName = ("LuxLens_Findings_{0}.csv" -f (Get-Date).ToString('yyyyMMdd_HHmmss'))
        if ($dlg.ShowDialog() -eq 'OK') {
            $script:GuiState.AllFindings | Select-Object Severity, Category, Id, Title, Detail, Recommendation |
                Export-Csv -LiteralPath $dlg.FileName -NoTypeInformation -Encoding UTF8 -Delimiter ';'
            $script:GuiState.Controls.statusLabel.Text = ("CSV saved: {0}" -f $dlg.FileName)
        }
    })
    $pnlFileTop.Controls.Add($btnCsv)

    # --------------------------------------------------------- Controls merken
    $c = $script:GuiState.Controls
    $c.form = $form
    $c.tabs = $tabs
    $c.chkAll = $chkAll
    $c.chkQuick = $chkQuick
    $c.chkDeep = $chkDeep
    $c.chkAnon = $chkAnon
    $c.chkZip = $chkZip
    $c.numEventDays = $numEventDays
    $c.numLogDays = $numLogDays
    $c.btnStart = $btnStart
    $c.btnCancel = $btnCancel
    $c.btnAdmin = $btnAdmin
    $c.lblSysInfo = $lblSysInfo
    $c.lblResultCount = $lblResultCount
    $c.cmbFilter = $cmbFilter
    $c.gridFindings = $gridFindings
    $c.txtDetail = $txtDetail
    $c.txtLog = $txtLog
    $c.progAnalysis = $progAnalysis
    $c.btnOpenReport = $btnOpenReport
    $c.btnOpenFolder = $btnOpenFolder
    $c.progRepair = $progRepair
    $c.txtRepairOutput = $txtRepairOutput
    $c.btnRepairStop = $btnRepairStop
    $c.listFiles = $listFiles
    $c.perfList = $perfList
    $c.btnPerfRefresh = $btnPerfRefresh
    $c.statusLabel = $statusLabel
    $c.txtPerfLog = $txtPerfLog
    $c.lblPerfStatus = $lblPerfStatus
    $c.lblPerfDot = $lblPerfDot

    # --------------------------------------------------------- Event-Handler
    $cmbFilter.Add_SelectedIndexChanged({ param($sender, $e) Refresh-FindingGrid })

    $btnPerfRefresh.Add_Click({ param($sender, $e) Update-PerformanceState })

    $tabs.Add_SelectedIndexChanged({
        param($sender, $e)
        $g = $script:GuiState.Controls
        if ($sender.SelectedIndex -eq 2) {
            if (-not $script:GuiState.PerfLoaded) {
                $script:GuiState.PerfLoaded = $true
                Update-PerformanceState
                Add-PerfActivity 'Performance tab ready - all actions are logged here.' 'Info'
            }
            Start-LuxSampler
            if ($g.monitorTimer) { $g.monitorTimer.Start() }
        } else {
            if ($g.monitorTimer) { $g.monitorTimer.Stop() }
            Stop-LuxSampler
        }
    })

    $gridFindings.Add_SelectionChanged({
        param($sender, $e)
        $g = $script:GuiState.Controls
        if ($g.gridFindings.SelectedRows.Count -gt 0) {
            $f = $g.gridFindings.SelectedRows[0].Tag
            if ($f) {
                $txt = ''
                if ($f.Detail) { $txt += "Details:   " + $f.Detail + "`r`n`r`n" }
                if ($f.Evidence) { $txt += "Evidence:  " + $f.Evidence + "`r`n`r`n" }
                if ($f.Recommendation) { $txt += "Recommendation: " + $f.Recommendation }
                if ($f.FixCommands -and $f.FixCommands.Count -gt 0) {
                    $txt += "`r`n`r`nFix commands:`r`n"
                    foreach ($fx in $f.FixCommands) { $txt += "  > " + $fx + "`r`n" }
                }
                $g.txtDetail.Text = $txt
            }
        }
    })

    $btnStart.Add_Click({
        param($sender, $e)
        $g = $script:GuiState.Controls
        if ($script:GuiState.Async) { return }

        $scopes = @()
        if ($g.chkAll.Checked) {
            $scopes = @('All')
        } else {
            foreach ($k in @('System', 'EventLog', 'AD', 'RDP', 'SQL', 'SAP', 'Network', 'Storage', 'Security', 'Tasks', 'Perf')) {
                $cb = $g[('chk' + $k)]
                if ($cb -and $cb.Checked) { $scopes += $k }
            }
        }
        if ($scopes.Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show('Please select at least one check area.', 'Note', 'OK', 'Information') | Out-Null
            return
        }

        $runBase = Join-Path $env:TEMP ('LuxLensRun_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $runBase -Force | Out-Null
        $logPath = Join-Path $runBase 'progress.log'
        $jsonlPath = Join-Path $runBase 'findings.jsonl'
        $resultPath = Join-Path $runBase 'result.json'

        $script:GuiState.Run = @{ LogPath = $logPath; JsonlPath = $jsonlPath; ResultPath = $resultPath; LogOffset = 0; JsonlOffset = 0; PollTimer = $null }
        $script:GuiState.AllFindings.Clear()
        $g.gridFindings.Rows.Clear()
        $g.txtLog.Clear()
        $g.txtDetail.Clear()
        $g.progAnalysis.Style = 'Marquee'
        Set-ButtonEnabled $g.btnStart $false 'Primary'
        Set-ButtonEnabled $g.btnCancel $true 'Danger'
        Set-ButtonEnabled $g.btnOpenReport $false 'Secondary'
        Set-ButtonEnabled $g.btnOpenFolder $false 'Secondary'
        $g.statusLabel.Text = 'Analysis running ...'

        # Befehl anfuehrungsfehler-sicher aufbauen (kodierter Befehl)
        $cmd = New-Object System.Text.StringBuilder
        [void]$cmd.AppendFormat("& '{0}' -Cli -NoOpen", ($script:GuiState.SelfPath -replace "'", "''"))
        [void]$cmd.AppendFormat(" -ScopeCsv '{0}'", ($scopes -join '|'))
        [void]$cmd.AppendFormat(" -EventDays {0}", [int]$g.numEventDays.Value)
        [void]$cmd.AppendFormat(" -LogDays {0}", [int]$g.numLogDays.Value)
        if ($g.chkQuick.Checked) { [void]$cmd.Append(' -Quick') }
        if ($g.chkDeep.Checked) { [void]$cmd.Append(' -Deep') }
        if ($g.chkAnon.Checked) { [void]$cmd.Append(' -Anonymize') }
        if ($g.chkZip.Checked) { [void]$cmd.Append(' -Zip') }
        [void]$cmd.AppendFormat(" -LiveLogPath '{0}'", ($logPath -replace "'", "''"))
        [void]$cmd.AppendFormat(" -LiveJsonlPath '{0}'", ($jsonlPath -replace "'", "''"))
        [void]$cmd.AppendFormat(" -ResultPath '{0}'", ($resultPath -replace "'", "''"))

        # Poll-Timer fuer Live-Daten
        $poll = New-Object System.Windows.Forms.Timer
        $poll.Interval = 450
        $poll.Add_Tick({
            $r = $script:GuiState.Run
            if (-not $r) { return }
            $g = $script:GuiState.Controls
            foreach ($line in (Read-FileTail -Path $r.LogPath -State $r -Key 'LogOffset')) {
                $color = 'Silver'
                if ($line -match '\[ERR \]') { $color = 'Salmon' }
                elseif ($line -match '\[WARN\]') { $color = 'Khaki' }
                elseif ($line -match '\[ OK \]') { $color = 'LightGreen' }
                elseif ($line -match '\[STEP\]') { $color = 'DeepSkyBlue' }
                Add-GuiLog $g.txtLog $line $color
            }
            foreach ($line in (Read-FileTail -Path $r.JsonlPath -State $r -Key 'JsonlOffset')) {
                try {
                    $f = $line | ConvertFrom-Json
                    [void]$script:GuiState.AllFindings.Add($f)
                    Add-FindingRow $g.gridFindings $f
                    $g.lblResultCount.Text = ("Matches: {0} of {1}" -f $g.gridFindings.Rows.Count, @($script:GuiState.AllFindings).Count)
                } catch { }
            }
        })
        $poll.Start()
        $script:GuiState.Run.PollTimer = $poll

        $completedHandler = {
            param($code)
            $g = $script:GuiState.Controls
            if ($script:GuiState.Run -and $script:GuiState.Run.PollTimer) {
                $script:GuiState.Run.PollTimer.Stop()
                $r = $script:GuiState.Run
                foreach ($line in (Read-FileTail -Path $r.LogPath -State $r -Key 'LogOffset')) {
                    Add-GuiLog $g.txtLog $line 'Silver'
                }
                foreach ($line in (Read-FileTail -Path $r.JsonlPath -State $r -Key 'JsonlOffset')) {
                    try {
                        $f = $line | ConvertFrom-Json
                        [void]$script:GuiState.AllFindings.Add($f)
                        Add-FindingRow $g.gridFindings $f
                    } catch { }
                }
            }
            $g.progAnalysis.Style = 'Continuous'
            $g.progAnalysis.Value = 100
            Set-ButtonEnabled $g.btnStart $true 'Primary'
            Set-ButtonEnabled $g.btnCancel $false 'Danger'

            $result = $null
            if ($script:GuiState.Run -and (Test-Path -LiteralPath $script:GuiState.Run.ResultPath)) {
                try { $result = Get-Content -LiteralPath $script:GuiState.Run.ResultPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
            }
            if ($result) {
                $script:GuiState.Result = $result
                Set-ButtonEnabled $g.btnOpenReport $true 'Secondary'
                Set-ButtonEnabled $g.btnOpenFolder $true 'Secondary'
                $counts = @()
                foreach ($p in $result.Counts.PSObject.Properties) { $counts += ("{0}: {1}" -f $p.Name, $p.Value) }
                $g.statusLabel.Text = ("Analysis finished in {0} s - {1}{2}" -f $result.DurationSec, ($counts -join ' | '), $(if ($result.AiAnonymized) { ' | AI log anonymized (GDPR)' } else { '' }))
                Add-GuiLog $g.txtLog ("=== Analysis completed (exit code {0}) ===" -f $code) 'LightGreen'

                $g.listFiles.Items.Clear()
                foreach ($fi in @($result.RawFiles)) {
                    $item = New-Object System.Windows.Forms.ListViewItem($fi.Name)
                    [void]$item.SubItems.Add($fi.SubDir)
                    [void]$item.SubItems.Add(("{0:N0} B" -f $fi.Bytes))
                    [void]$item.SubItems.Add($fi.Path)
                    $item.Tag = $fi.Path
                    [void]$g.listFiles.Items.Add($item)
                }
                foreach ($extra in @($result.ReportPath, $result.JsonPath, $result.AiLogPath, $result.ZipPath)) {
                    if ($extra -and (Test-Path -LiteralPath $extra)) {
                        $it = Get-Item -LiteralPath $extra
                        $item = New-Object System.Windows.Forms.ListViewItem($it.Name)
                        [void]$item.SubItems.Add('Bericht')
                        [void]$item.SubItems.Add(("{0:N0} B" -f $it.Length))
                        [void]$item.SubItems.Add($it.FullName)
                        $item.Tag = $it.FullName
                        [void]$g.listFiles.Items.Add($item)
                    }
                }
                $summary = "Analysis completed.`r`n`r`nSeverities: " + ($counts -join ', ') + "`r`n`r`nReport: " + $result.ReportPath
                [System.Windows.Forms.MessageBox]::Show($summary, 'LuxLens', 'OK', 'Information') | Out-Null
            } else {
                $g.statusLabel.Text = 'Analysis finished (no result file found)'
                Add-GuiLog $g.txtLog ("=== Analysis finished with exit code {0} ===" -f $code) 'Orange'
            }
        }

        $outputHandler = { param($line, $stream) }

        if ($script:GuiState.SelfMode -eq 'Exe') {
            # EXE direkt starten: Parameter werden von der EXE gebunden,
            # und der Prozess endet erst nach Abschluss der Analysis.
            $argList = @(
                '-Cli', '-NoOpen',
                ('-ScopeCsv "{0}"' -f ($scopes -join '|')),
                ('-EventDays {0}' -f [int]$g.numEventDays.Value),
                ('-LogDays {0}' -f [int]$g.numLogDays.Value)
            )
            if ($g.chkQuick.Checked) { $argList += '-Quick' }
            if ($g.chkZip.Checked) { $argList += '-Zip' }
        if ($g.chkDeep.Checked) { $argList += '-Deep' }
        if ($g.chkAnon.Checked) { $argList += '-Anonymize' }
            $argList += ('-LiveLogPath "{0}"' -f $logPath)
            $argList += ('-LiveJsonlPath "{0}"' -f $jsonlPath)
            $argList += ('-ResultPath "{0}"' -f $resultPath)
            Start-GuiProcess -FilePath $script:GuiState.SelfPath -Arguments $argList -OnOutput $outputHandler -OnCompleted $completedHandler
        } else {
            Start-GuiEncodedCommand -Command $cmd.ToString() -OnOutput $outputHandler -OnCompleted $completedHandler
        }
    })

    $btnCancel.Add_Click({
        param($sender, $e)
        if ($sender.Tag -eq 'off') { return }
        if (Confirm-LuxDialog -Message 'Really cancel the analysis?' -Caption 'Cancel Analysis') {
            Stop-GuiProcess
            $g = $script:GuiState.Controls
            $g.progAnalysis.Style = 'Continuous'
            Set-ButtonEnabled $g.btnStart $true 'Primary'
            Set-ButtonEnabled $g.btnCancel $false 'Danger'
            $g.statusLabel.Text = 'Analysis cancelled'
        }
    })

    $btnOpenReport.Add_Click({
        param($sender, $e)
        if ($script:GuiState.Result -and $script:GuiState.Result.ReportPath) { Invoke-Item -Path $script:GuiState.Result.ReportPath }
    })
    $btnOpenFolder.Add_Click({
        param($sender, $e)
        if ($script:GuiState.Result -and $script:GuiState.Result.OutDir) { explorer.exe $script:GuiState.Result.OutDir }
    })

    $form.Add_Shown({
        $g = $script:GuiState.Controls
        $g.statusLabel.Text = 'Collecting system info ...'
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $ctx = Get-SystemContext
            $admin = if (Test-IsAdmin) { 'yes' } else { 'no' }
            $g.lblSysInfo.Text = ("Host    : {0}`r`nSystem  : {1}`r`nRole    : {2}`r`nDomain  : {3}`r`nCPU/RAM : {4} cores / {5} GB`r`nAdmin   : {6}" -f `
                $ctx.Hostname, $ctx.OS, $ctx.DomainRoleName, $ctx.Domain, $ctx.CPUCores, $ctx.TotalRAM_GB, $admin)
            if (Test-IsAdmin) { $g.btnAdmin.Visible = $false }
            $g.statusLabel.Text = 'Ready - start an analysis or choose a repair tool.'
        } catch {
            $g.lblSysInfo.Text = 'System info not available.'
            $g.statusLabel.Text = 'Bereit'
        }
    })

    $form.Add_FormClosing({
        param($sender, $e)
        Stop-LuxSampler
        if ($script:GuiState.Async) {
            if (-not (Confirm-LuxDialog -Message 'An operation is still running. Really quit?' -Caption 'Quit')) {
                $e.Cancel = $true
                return
            }
            Stop-GuiProcess
        }
    })

    [System.Windows.Forms.Application]::Run($form)
}
