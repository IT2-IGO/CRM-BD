<#
.SYNOPSIS
  Builds the Android launcher icons from the Sales CRM logo (mobile/assets/App Logo/Sales CRM Growth Logo.png).

.DESCRIPTION
  Writes, under mobile/android/app/src/main/res:
    mipmap-*/ic_launcher.png              the classic square icon (every Android version)
    mipmap-*/ic_launcher_foreground.png   the foreground of the adaptive icon (Android 8+), kept inside the
                                          centre "safe zone" so no launcher shape (circle, squircle, ...) cuts it
    mipmap-anydpi-v26/ic_launcher.xml     the adaptive icon (background colour + that foreground)
    values/ic_launcher_background.xml     the background colour, taken from the logo's own background

  By default the icon uses the EMBLEM only (the colourful mark): at launcher size the "SalesCRM" wordmark is
  too small to read, and the phone already prints the app name under the icon. Pass -FullLogo to use the
  whole picture, wordmark included.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\make-app-icons.ps1
  powershell -ExecutionPolicy Bypass -File scripts\make-app-icons.ps1 -FullLogo
#>
param(
  [string]$Logo = (Join-Path (Split-Path -Parent $PSScriptRoot) 'mobile\assets\App Logo\Sales CRM Growth Logo.png'),
  [switch]$FullLogo
)

$ErrorActionPreference = 'Stop'
$res = Join-Path (Split-Path -Parent $PSScriptRoot) 'mobile\android\app\src\main\res'
if (-not (Test-Path $Logo)) { throw "Logo not found: $Logo" }
if (-not (Test-Path $res)) { throw "Android resources not found: $res" }

Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class IconMaker
{
    // The box around everything that differs from the background colour, looking only at rows above maxY
    // (so the wordmark under the emblem is left out).
    public static Rectangle ContentBounds(Bitmap src, Color bg, int maxY, int tolerance)
    {
        int w = src.Width, h = Math.Min(src.Height, maxY);
        BitmapData d = src.LockBits(new Rectangle(0, 0, src.Width, src.Height), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
        byte[] px = new byte[d.Stride * src.Height];
        Marshal.Copy(d.Scan0, px, 0, px.Length);
        src.UnlockBits(d);
        int minX = w, minY = h, maxX = -1, maxYFound = -1;
        for (int y = 0; y < h; y++)
        {
            int row = y * d.Stride;
            for (int x = 0; x < w; x++)
            {
                int i = row + x * 3; // BGR
                int diff = Math.Max(Math.Abs(px[i + 2] - bg.R), Math.Max(Math.Abs(px[i + 1] - bg.G), Math.Abs(px[i] - bg.B)));
                if (diff > tolerance)
                {
                    if (x < minX) minX = x;
                    if (x > maxX) maxX = x;
                    if (y < minY) minY = y;
                    if (y > maxYFound) maxYFound = y;
                }
            }
        }
        if (maxX < 0) return new Rectangle(0, 0, w, h);
        return new Rectangle(minX, minY, maxX - minX + 1, maxYFound - minY + 1);
    }

    // The average colour of the four corner patches of an area: the logo's own background right next to
    // the part we use, so the fill colour matches it exactly and no box shows around it.
    public static Color CornerAverage(Bitmap src, Rectangle area, int patch)
    {
        long r = 0, g = 0, b = 0, n = 0;
        int[] xs = { area.Left, area.Right - patch };
        int[] ys = { area.Top, area.Bottom - patch };
        foreach (int x0 in xs)
            foreach (int y0 in ys)
                for (int y = y0; y < y0 + patch; y++)
                    for (int x = x0; x < x0 + patch; x++)
                    {
                        Color c = src.GetPixel(x, y);
                        r += c.R; g += c.G; b += c.B; n++;
                    }
        return Color.FromArgb((int)(r / n), (int)(g / n), (int)(b / n));
    }

    // A square canvas filled with bg, the chosen part of the logo centred in it and scaled to `fraction` of
    // the canvas (its longer side).
    public static void Render(Bitmap src, Rectangle area, int size, double fraction, Color bg, string outPath)
    {
        using (Bitmap canvas = new Bitmap(size, size, PixelFormat.Format32bppArgb))
        using (Graphics g = Graphics.FromImage(canvas))
        {
            g.Clear(bg);
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.SmoothingMode = SmoothingMode.HighQuality;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.CompositingQuality = CompositingQuality.HighQuality;
            double scale = (size * fraction) / Math.Max(area.Width, area.Height);
            int tw = (int)Math.Round(area.Width * scale), th = (int)Math.Round(area.Height * scale);
            Rectangle dest = new Rectangle((size - tw) / 2, (size - th) / 2, tw, th);
            using (var attrs = new ImageAttributes())
            {
                attrs.SetWrapMode(WrapMode.TileFlipXY); // no light fringe at the edges
                g.DrawImage(src, dest, area.X, area.Y, area.Width, area.Height, GraphicsUnit.Pixel, attrs);
            }
            canvas.Save(outPath, ImageFormat.Png);
        }
    }
}
'@ -ReferencedAssemblies System.Drawing

$src = New-Object System.Drawing.Bitmap $Logo
try {
  $bg = $src.GetPixel(4, 4)
  $bgHex = '#{0:X2}{1:X2}{2:X2}' -f $bg.R, $bg.G, $bg.B

  if ($FullLogo) {
    $area = New-Object System.Drawing.Rectangle 0, 0, $src.Width, $src.Height
    $legacyFraction = 0.90   # classic icon: the whole picture almost edge to edge
    $adaptiveFraction = 0.60 # adaptive: inside the safe zone
  } else {
    $area = [IconMaker]::ContentBounds($src, $bg, [int]($src.Height * 0.66), 24)
    $legacyFraction = 0.80
    $adaptiveFraction = 0.58
  }
  # Fill colour = the logo's own background beside the area used (so there is no visible box around it).
  $bg = [IconMaker]::CornerAverage($src, $area, 8)
  $bgHex = '#{0:X2}{1:X2}{2:X2}' -f $bg.R, $bg.G, $bg.B
  Write-Host "Logo area used: $($area.X),$($area.Y) $($area.Width)x$($area.Height)   background $bgHex" -ForegroundColor Cyan

  # density -> (legacy launcher px, adaptive layer px)  [48dp / 108dp at each density]
  $sizes = [ordered]@{ mdpi = @(48, 108); hdpi = @(72, 162); xhdpi = @(96, 216); xxhdpi = @(144, 324); xxxhdpi = @(192, 432) }
  foreach ($d in $sizes.Keys) {
    $dir = Join-Path $res "mipmap-$d"
    New-Item -ItemType Directory -Force $dir | Out-Null
    [IconMaker]::Render($src, $area, $sizes[$d][0], $legacyFraction, $bg, (Join-Path $dir 'ic_launcher.png'))
    [IconMaker]::Render($src, $area, $sizes[$d][1], $adaptiveFraction, $bg, (Join-Path $dir 'ic_launcher_foreground.png'))
    Write-Host ("  mipmap-{0,-8} ic_launcher.png {1}px, ic_launcher_foreground.png {2}px" -f $d, $sizes[$d][0], $sizes[$d][1])
  }
} finally {
  $src.Dispose()
}

# The adaptive icon (Android 8+): background colour + the foreground made above.
$any = Join-Path $res 'mipmap-anydpi-v26'
New-Item -ItemType Directory -Force $any | Out-Null
# Written as UTF-8 WITHOUT a byte-order mark (Set-Content -Encoding UTF8 adds one, which Android's resource
# compiler does not like at the start of an XML file).
$utf8NoBom = New-Object System.Text.UTF8Encoding $false

$adaptiveXml = @'
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
'@
[System.IO.File]::WriteAllText((Join-Path $any 'ic_launcher.xml'), $adaptiveXml, $utf8NoBom)

$colorXml = @"
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">$bgHex</color>
</resources>
"@
[System.IO.File]::WriteAllText((Join-Path $res 'values\ic_launcher_background.xml'), $colorXml, $utf8NoBom)

Write-Host 'Done. Rebuild the app to see the new icon.' -ForegroundColor Green
