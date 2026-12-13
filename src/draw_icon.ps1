# ============================================================================
#  LuxLens - draw_icon.ps1
#  Zeichnet das LuxLens-App-Icon im Lux-Stil (lila Kachel, Low-Poly-Emblem,
#  bernsteinfarbener Akzent) - eigenstaendiges Motiv: Lupe mit Hexagon-Kern.
# ============================================================================
param(
    [int]$Size = 1024,
    [string]$OutPng = (Join-Path $PSScriptRoot 'icon_source.png')
)

Add-Type -AssemblyName System.Drawing

function New-Poly {
    param([int[][]]$Points)
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $pts = @()
    foreach ($p in $Points) { $pts += (New-Object System.Drawing.Point($p[0], $p[1])) }
    $path.AddPolygon($pts)
    return $path
}

$bmp = New-Object System.Drawing.Bitmap($Size, $Size)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = 'AntiAlias'
$g.Clear([System.Drawing.Color]::Transparent)

$s = $Size / 1024.0   # Skalierungsfaktor
function P([int]$x, [int]$y) { return New-Object System.Drawing.Point([int]($x * $s), [int]($y * $s)) }

# ---------------------------------------------------------------- Kachel
$tilePath = New-Object System.Drawing.Drawing2D.GraphicsPath
$r = 170
$tilePath.AddArc(32, 32, $r * 2, $r * 2, 180, 90)
$tilePath.AddArc(992 - $r * 2, 32, $r * 2, $r * 2, 270, 90)
$tilePath.AddArc(992 - $r * 2, 992 - $r * 2, $r * 2, $r * 2, 0, 90)
$tilePath.AddArc(32, 992 - $r * 2, $r * 2, $r * 2, 90, 90)
$tilePath.CloseFigure()

$grad = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    (New-Object System.Drawing.Point(0, 0)), (New-Object System.Drawing.Point(0, 1024)),
    [System.Drawing.Color]::FromArgb(255, 122, 47, 207), [System.Drawing.Color]::FromArgb(255, 52, 14, 112))
$g.FillPath($grad, $tilePath)

# ---------------------------------------------------------------- Farben
$navy    = [System.Drawing.Color]::FromArgb(255, 43, 45, 66)     # Konturen
$navyMid = [System.Drawing.Color]::FromArgb(255, 58, 61, 88)     # Linsen-Innenflaeche
$beige   = [System.Drawing.Color]::FromArgb(255, 232, 224, 219)
$beigeHi = [System.Drawing.Color]::FromArgb(255, 244, 238, 233)
$beigeMd = [System.Drawing.Color]::FromArgb(255, 199, 182, 171)
$beigeDk = [System.Drawing.Color]::FromArgb(255, 169, 146, 132)
$amber   = [System.Drawing.Color]::FromArgb(255, 242, 160, 35)
$amberDk = [System.Drawing.Color]::FromArgb(255, 214, 132, 20)
$amberHi = [System.Drawing.Color]::FromArgb(255, 249, 199, 110)

$navyBrush = New-Object System.Drawing.SolidBrush($navy)
$navyMidBrush = New-Object System.Drawing.SolidBrush($navyMid)
$beigeBrush = New-Object System.Drawing.SolidBrush($beige)
$beigeHiBrush = New-Object System.Drawing.SolidBrush($beigeHi)
$beigeMdBrush = New-Object System.Drawing.SolidBrush($beigeMd)
$beigeDkBrush = New-Object System.Drawing.SolidBrush($beigeDk)
$amberBrush = New-Object System.Drawing.SolidBrush($amber)
$amberDkBrush = New-Object System.Drawing.SolidBrush($amberDk)
$amberHiBrush = New-Object System.Drawing.SolidBrush($amberHi)

# ---------------------------------------------------------------- Griff (unter der Linse)
$handlePath = New-Object System.Drawing.Drawing2D.GraphicsPath
$handlePath.AddPolygon(@(
    (P 596 588), (P 812 804),
    (P 772 872), (P 690 900), (P 648 856),
    (P 524 632)))
$g.FillPath($navyBrush, $handlePath)          # Navy-Kontur durch Ueberzeichnen
$handleInner = New-Object System.Drawing.Drawing2D.GraphicsPath
$handleInner.AddPolygon(@(
    (P 612 616), (P 792 796),
    (P 762 842), (P 704 862), (P 674 830),
    (P 548 646)))
$g.FillPath($beigeBrush, $handleInner)
# Facetten am Griff
$g.SetClip($handleInner)
$g.FillPolygon($beigeMdBrush, @((P 612 616), (P 792 796), (P 674 830)))
$g.FillPolygon($beigeHiBrush, @((P 792 796), (P 762 842), (P 704 862), (P 674 830)))
$g.ResetClip()

# ---------------------------------------------------------------- Linse
$lensCx = 442; $lensCy = 430
$g.FillEllipse($navyBrush, ($lensCx - 290), ($lensCy - 290), 580, 580)   # Navy-Aussenkante
$g.FillEllipse($beigeBrush, ($lensCx - 252), ($lensCy - 252), 504, 504)  # Beige Ring
# Facetten im Ring
$ringClip = New-Object System.Drawing.Drawing2D.GraphicsPath
$ringClip.AddEllipse(($lensCx - 252), ($lensCy - 252), 504, 504)
$g.SetClip($ringClip)
$g.FillPolygon($beigeHiBrush, @((P 190 220), (P 442 140), (P 330 320)))
$g.FillPolygon($beigeMdBrush, @((P 442 140), (P 700 240), (P 520 330)))
$g.FillPolygon($beigeMdBrush, @((P 190 220), (P 330 320), (P 200 470)))
$g.FillPolygon($beigeDkBrush, @((P 200 470), (P 330 320), (P 360 560)))
$g.FillPolygon($beigeDkBrush, @((P 700 240), (P 690 430), (P 520 330)))
$g.FillPolygon($beigeMdBrush, @((P 360 560), (P 520 610), (P 300 640)))
$g.FillPolygon($beigeHiBrush, @((P 520 610), (P 690 430), (P 660 590)))
$g.ResetClip()

# Innere Linse
$g.FillEllipse($navyBrush, ($lensCx - 196), ($lensCy - 196), 392, 392)
$g.FillEllipse($navyMidBrush, ($lensCx - 172), ($lensCy - 172), 344, 344)

# ---------------------------------------------------------------- Hexagon (Amber-Kern)
function HexPoints([int]$cx, [int]$cy, [int]$rad) {
    $pts = @()
    for ($i = 0; $i -lt 6; $i++) {
        $angle = [Math]::PI / 180 * (60 * $i - 90)
        $pts += (New-Object System.Drawing.Point([int](($cx + $rad * [Math]::Cos($angle)) * $s), [int](($cy + $rad * [Math]::Sin($angle)) * $s)))
    }
    return $pts
}
$g.FillPolygon($navyBrush, (HexPoints $lensCx $lensCy 158))     # Navy-Fassung
$g.FillPolygon($amberBrush, (HexPoints $lensCx $lensCy 118))    # Amber-Kern
# Facetten im Kern
$hexClip = New-Object System.Drawing.Drawing2D.GraphicsPath
$hexClip.AddPolygon((HexPoints $lensCx $lensCy 118))
$g.SetClip($hexClip)
$g.FillPolygon($amberHiBrush, @((P 350 330), (P 442 300), (P 390 380)))
$g.FillPolygon($amberDkBrush, @((P 442 300), (P 540 350), (P 470 420)))
$g.FillPolygon($amberDkBrush, @((P 390 470), (P 470 420), (P 420 520)))
$g.ResetClip()

# ---------------------------------------------------------------- Glanzlicht
$g.FillPolygon($beigeHiBrush, @((P 262 252), (P 330 196), (P 302 288)))

$g.Dispose()
$bmp.Save($OutPng, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
Write-Host ("Icon-Quelle gezeichnet: {0} ({1}x{1})" -f $OutPng, $Size)
