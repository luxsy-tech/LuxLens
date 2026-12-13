# ============================================================================
#  LuxLens - make_icon.ps1
#  Baut eine Mehrformat-ICO aus einem PNG (Lux-Stil: lila Kachel mit Luchs).
#  Format: klassische BMP-Eintraege (16-128 px) + PNG-Eintrag (256 px) -
#  maximale Kompatibilitaet mit Explorer, Taskbar und Compilern.
# ============================================================================
param(
    [string]$SourcePng = 'C:\Users\Administrator\Desktop\Luxbox-Dev\build\icon.png',
    [string]$OutIco = (Join-Path $PSScriptRoot 'LuxLens.ico')
)

Add-Type -AssemblyName System.Drawing
$src = [System.Drawing.Image]::FromFile($SourcePng)
$sizes = @(16, 24, 32, 48, 64, 128)
$pngSize = 256

function Get-IconBmpEntry {
    param($image, [int]$s)
    $bmp = New-Object System.Drawing.Bitmap($s, $s)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.DrawImage($image, 0, 0, $s, $s)
    $g.Dispose()

    # Pixel auslesen (32 bpp, BGRA)
    $rect = New-Object System.Drawing.Rectangle(0, 0, $s, $s)
    $data = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $raw = New-Object byte[] ($s * $s * 4)
    [System.Runtime.InteropServices.Marshal]::Copy($data.Scan0, $raw, 0, $raw.Length)
    $bmp.UnlockBits($data)
    $bmp.Dispose()

    # ICO-BMP ist bottom-up: Zeilenreihenfolge umkehren
    $bgra = New-Object byte[] ($s * $s * 4)
    for ($y = 0; $y -lt $s; $y++) {
        [Array]::Copy($raw, ($y * $s * 4), $bgra, (($s - 1 - $y) * $s * 4), ($s * 4))
    }

    # BITMAPINFOHEADER (Hoehe = 2 * s wegen AND-Maske)
    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    $bw.Write([uint32]40)                 # biSize
    $bw.Write([int32]$s)                  # biWidth
    $bw.Write([int32]($s * 2))            # biHeight (XOR + AND)
    $bw.Write([uint16]1)                  # biPlanes
    $bw.Write([uint16]32)                 # biBitCount
    $bw.Write([uint32]0)                  # biCompression = BI_RGB
    $bw.Write([uint32]($s * $s * 4))      # biSizeImage
    $bw.Write([int32]0); $bw.Write([int32]0); $bw.Write([int32]0); $bw.Write([int32]0)
    $bw.Write($bgra)
    $andRow = [Math]::Ceiling($s / 32.0) * 4
    $bw.Write((New-Object byte[] ([int]($andRow * $s))))   # AND-Maske: alles transparent-frei (0)
    $bw.Flush()
    return $ms.ToArray()
}

function Get-IconPngEntry {
    param($image, [int]$s)
    $bmp = New-Object System.Drawing.Bitmap($s, $s)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.DrawImage($image, 0, 0, $s, $s)
    $g.Dispose()
    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    return $ms.ToArray()
}

$entries = @()
foreach ($s in $sizes) {
    $entries += [pscustomobject]@{ Size = $s; Data = [byte[]](Get-IconBmpEntry -image $src -s $s) }
}
$entries += [pscustomobject]@{ Size = 256; Data = [byte[]](Get-IconPngEntry -image $src -s $pngSize) }
$src.Dispose()

$fs = [System.IO.File]::Create($OutIco)
$bw = New-Object System.IO.BinaryWriter($fs)
$bw.Write([uint16]0)                       # reserviert
$bw.Write([uint16]1)                       # Typ: Icon
$bw.Write([uint16]$entries.Count)          # Anzahl Bilder

$offset = 6 + (16 * $entries.Count)
foreach ($e in $entries) {
    $bw.Write([byte]$(if ($e.Size -ge 256) { 0 } else { $e.Size }))
    $bw.Write([byte]$(if ($e.Size -ge 256) { 0 } else { $e.Size }))
    $bw.Write([byte]0)
    $bw.Write([byte]0)
    $bw.Write([uint16]1)
    $bw.Write([uint16]32)
    $bw.Write([uint32]$e.Data.Length)
    $bw.Write([uint32]$offset)
    $offset += $e.Data.Length
}
foreach ($e in $entries) { $bw.Write($e.Data) }
$bw.Close()
$fs.Close()

Write-Host ("Icon erstellt: {0} ({1:N0} Bytes, {2} Groessen)" -f $OutIco, (Get-Item $OutIco).Length, $entries.Count)
