<#
.SYNOPSIS
    Draws Football Season Tracker's icon: a white football on a solid rounded tile in the app's colour.

.DESCRIPTION
    Writes assets\Football-Season-Tracker.ico (16, 20, 24, 32, 40, 48 and 64 pixels as bitmaps, 256 as PNG, each
    drawn at its own size so small ones stay sharp) and assets\Football-Season-Tracker.png (256 pixels, for the
    README and About box). The tile fills the whole square, so the taskbar icon is full size and solid. Run it
    again with -Colour when the app's colour changes ($script:AccentColour in src\Football-Season-Tracker.ps1).

.EXAMPLE
    .\tools\Make-Icon.ps1 -Colour '#1C3F94'

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour = '#1C3F94',
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) 'assets' }
Add-Type -AssemblyName System.Drawing

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function Get-Pentagon([single]$Cx, [single]$Cy, [single]$R, [double]$Turn) {
    <# The five corners of a pentagon, the first pointing at angle Turn (degrees, 0 = up). #>
    return [Drawing.PointF[]]@(for ($i = 0; $i -lt 5; $i++) {
            $a = ($Turn + 72 * $i - 90) * [Math]::PI / 180
            New-Object Drawing.PointF ([single]($Cx + $R * [Math]::Cos($a))), ([single]($Cy + $R * [Math]::Sin($a)))
        })
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top  = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 30), [Math]::Min(255, $base.G + 30), [Math]::Min(255, $base.B + 30))
    $dark = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.55), [int]($base.G * 0.55), [int]($base.B * 0.55))
    $ink  = [Drawing.Color]::FromArgb(255, 32, 36, 44)

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($Size -le 24) { $s * 0.16 } else { $s * 0.2 }
    $tile = New-RoundRect 0 0 $s $s $r
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $base, 90.0
    $g.FillPath($brush, $tile)

    # The ball: white, a dark pentagon in the middle and the seams out to five half-patches at the edge.
    $cx = $s * 0.5; $cy = $s * 0.5
    $br = if ($Size -ge 32) { $s * 0.36 } elseif ($Size -le 20) { $s * 0.43 } else { $s * 0.40 }
    $ball = New-Object Drawing.RectangleF ($cx - $br), ($cy - $br), (2 * $br), (2 * $br)
    if ($Size -ge 32) { $g.FillEllipse((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(70, 0, 0, 0))), ($cx - $br + $s * 0.02), ($cy - $br + $s * 0.03), (2 * $br), (2 * $br)) }
    $g.FillEllipse([Drawing.Brushes]::White, $ball)
    $clip = New-Object Drawing.Drawing2D.GraphicsPath; $clip.AddEllipse($ball)
    $g.SetClip($clip)
    $inkBrush = New-Object Drawing.SolidBrush $ink
    $pr = $br * 0.36
    $mid = Get-Pentagon $cx $cy $pr 0
    $g.FillPolygon($inkBrush, $mid)
    if ($Size -ge 24) {
        $seam = New-Object Drawing.Pen $ink, ([single][Math]::Max(1, $s * 0.022))
        for ($i = 0; $i -lt 5; $i++) {
            $a = (72 * $i - 90) * [Math]::PI / 180
            $out = New-Object Drawing.PointF ([single]($cx + $br * 0.72 * [Math]::Cos($a))), ([single]($cy + $br * 0.72 * [Math]::Sin($a)))
            $g.DrawLine($seam, $mid[$i], $out)
            # A patch at the edge, centred just inside the rim.
            $pc = Get-Pentagon ([single]($cx + $br * 1.02 * [Math]::Cos($a))) ([single]($cy + $br * 1.02 * [Math]::Sin($a))) ($pr * 0.95) (72 * $i + 36)
            $g.FillPolygon($inkBrush, $pc)
        }
    }
    $g.ResetClip()
    $rim = New-Object Drawing.Pen $dark, ([single][Math]::Max(1, $s * 0.02))
    $g.DrawEllipse($rim, $ball)
    $g.Dispose()
    return $bmp
}

function Get-DibBytes([Drawing.Bitmap]$Bmp) {
    <# One .ico entry as a 32-bit bitmap (BITMAPINFOHEADER, the pixels bottom-up, then an all-clear AND mask). #>
    $n = $Bmp.Width
    $ms = New-Object IO.MemoryStream; $bw = New-Object IO.BinaryWriter $ms
    $bw.Write([uint32]40); $bw.Write([int32]$n); $bw.Write([int32]($n * 2)); $bw.Write([uint16]1); $bw.Write([uint16]32)
    $bw.Write([uint32]0); $bw.Write([uint32]0); $bw.Write([int32]0); $bw.Write([int32]0); $bw.Write([uint32]0); $bw.Write([uint32]0)
    for ($y = $n - 1; $y -ge 0; $y--) { for ($x = 0; $x -lt $n; $x++) { $c = $Bmp.GetPixel($x, $y); $bw.Write([byte]$c.B); $bw.Write([byte]$c.G); $bw.Write([byte]$c.R); $bw.Write([byte]$c.A) } }
    $maskRow = [int]([Math]::Ceiling($n / 32.0) * 4)
    $bw.Write((New-Object byte[] ($maskRow * $n)))
    $bw.Flush()
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$parts = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    if ($sz -eq 256) {
        $ms = New-Object IO.MemoryStream
        $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        $img.Save((Join-Path $OutDir 'Football-Season-Tracker.png'), [Drawing.Imaging.ImageFormat]::Png)
        , $ms.ToArray()
    } else { , (Get-DibBytes $img) }
    $img.Dispose()
}
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $parts[$i].Length
    $bw.Write([byte]($sz % 256)); $bw.Write([byte]($sz % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($pn in $parts) { $bw.Write($pn) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir 'Football-Season-Tracker.ico'), $out.ToArray())
Write-Output "Football-Season-Tracker.ico ($($sizes -join ', ') px) and Football-Season-Tracker.png in $OutDir, colour $Colour"
