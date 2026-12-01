# Gera src/Dreamland.Launcher/skin.png a partir da arte do launcher, apagando os textos de exemplo
# ("BAIXANDO ATUALIZAÇÃO...", "0%", "Arquivo: -" etc.) e esvaziando a barra de progresso.
# O launcher desenha esses valores em tempo real por cima da arte.
#
# Uso: powershell -File tools\clean-skin.ps1 "C:\caminho\Lançador Fantasia ChaosAge Dourado.png"
param([Parameter(Mandatory = $true)][string]$Source)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class SkinCleaner
{
    static int Lum(int[] p, int i) { int c = p[i]; return (((c >> 16) & 255) * 3 + ((c >> 8) & 255) * 6 + (c & 255)) / 10; }

    // Apaga o texto claro de uma região: pixels acima do limiar (mais uma margem) viram
    // a interpolação horizontal entre os pixels de fundo mais próximos da mesma linha.
    public static void EraseText(int[] px, int w, int x0, int y0, int x1, int y1, int threshold, int grow)
    {
        for (int y = y0; y < y1; y++)
        {
            bool[] mask = new bool[x1 - x0];
            for (int x = x0; x < x1; x++)
            {
                bool hit = false;
                for (int dy = -grow; dy <= grow && !hit; dy++)
                    for (int dx = -grow; dx <= grow && !hit; dx++)
                    {
                        int yy = y + dy, xx = x + dx;
                        if (xx >= x0 && xx < x1 && yy >= y0 && yy < y1 && Lum(px, yy * w + xx) > threshold) hit = true;
                    }
                mask[x - x0] = hit;
            }
            int run = -1;
            for (int x = x0; x <= x1; x++)
            {
                bool m = x < x1 && mask[x - x0];
                if (m && run < 0) run = x;
                if (!m && run >= 0)
                {
                    int l = Math.Max(x0, run - 1), r = Math.Min(x1 - 1, x);
                    int cl = px[y * w + l], cr = px[y * w + r];
                    if (run - 1 < x0) cl = cr;
                    if (x >= x1) cr = cl;
                    for (int k = run; k < x; k++)
                    {
                        float t = (k - run + 1f) / (x - run + 1f);
                        px[y * w + k] = Mix(cl, cr, t);
                    }
                    run = -1;
                }
            }
        }
    }

    // Área de fundo liso (neblina): cada coluna vira um degradê entre a linha de cima e a de baixo,
    // misturado com o original perto das bordas laterais para não deixar emenda.
    public static void FillVertical(int[] px, int w, int x0, int y0, int x1, int y1, int feather)
    {
        FillVertical(px, w, x0, y0, x1, y1, feather, y1 + 2);
    }

    // bottomRow: linha usada como base (a de cima de novo quando embaixo há um enfeite brilhante).
    public static void FillVertical(int[] px, int w, int x0, int y0, int x1, int y1, int feather, int bottomRow)
    {
        int[] tops = Smooth(px, w, y0 - 3, x0, x1, 30), bottoms = Smooth(px, w, bottomRow, x0, x1, 30);
        for (int x = x0; x < x1; x++)
        {
            int top = tops[x - x0], bottom = bottoms[x - x0];
            float edge = Math.Min(1f, Math.Min(x - x0, x1 - 1 - x) / (float)feather);
            for (int y = y0; y < y1; y++)
            {
                int fill = Mix(top, bottom, (y - y0 + 1f) / (y1 - y0 + 1f));
                px[y * w + x] = Mix(px[y * w + x], fill, edge);
            }
        }
    }

    // Painel liso: cada linha vira um degradê entre a média das bordas esquerda e direita da região.
    public static void FillHorizontal(int[] px, int w, int x0, int y0, int x1, int y1, int edge)
    {
        for (int y = y0; y < y1; y++)
        {
            int l = Avg(px, w, y, x0, x0 + edge), r = Avg(px, w, y, x1 - edge, x1);
            for (int x = x0 + edge; x < x1 - edge; x++)
                px[y * w + x] = Mix(l, r, (x - x0 - edge + 1f) / (x1 - x0 - 2 * edge + 1f));
        }
    }

    static int Avg(int[] px, int w, int y, int a, int b)
    {
        int r = 0, g = 0, bl = 0, n = 0;
        for (int x = a; x < b; x++) { int c = px[y * w + x]; r += (c >> 16) & 255; g += (c >> 8) & 255; bl += c & 255; n++; }
        return unchecked((int)0xFF000000) | ((r / n) << 16) | ((g / n) << 8) | (bl / n);
    }

    // Média de uma linha numa janela de ±radius pixels (sem riscos ao interpolar).
    static int[] Smooth(int[] px, int w, int y, int x0, int x1, int radius)
    {
        var o = new int[x1 - x0];
        for (int x = x0; x < x1; x++)
        {
            int r = 0, g = 0, b = 0, n = 0;
            for (int k = Math.Max(0, x - radius); k <= Math.Min(w - 1, x + radius); k++)
            {
                int c = px[y * w + k]; r += (c >> 16) & 255; g += (c >> 8) & 255; b += c & 255; n++;
            }
            o[x - x0] = unchecked((int)0xFF000000) | ((r / n) << 16) | ((g / n) << 8) | (b / n);
        }
        return o;
    }

    // Miolo inteiro de uma faixa da barra vira a cor da parte vazia da mesma linha.
    public static void FlatBar(int[] px, int w, int x0, int x1, int y0, int y1, int sampleX)
    {
        for (int y = y0; y < y1; y++)
        {
            int c = px[y * w + sampleX];
            for (int x = x0; x < x1; x++) px[y * w + x] = c;
        }
    }

    // Barra de progresso: cada linha do miolo vira a cor da parte vazia (amostrada à direita).
    public static void EmptyBar(int[] px, int w, int x0, int x1, int y0, int y1, int sampleX)
    {
        for (int y = y0; y < y1; y++)
        {
            int c = px[y * w + sampleX];
            for (int x = x0; x < x1; x++)
            {
                int i = y * w + x, p = px[i];
                int r = (p >> 16) & 255, g = (p >> 8) & 255, b = p & 255;
                // Preenchimento amarelo/laranja e o brilho dele; a moldura dourada fica fora do miolo.
                if (r > 30 && r > b + 12) px[i] = c;
            }
        }
    }

    static int Mix(int a, int b, float t)
    {
        int ar = (a >> 16) & 255, ag = (a >> 8) & 255, ab = a & 255;
        int br = (b >> 16) & 255, bg = (b >> 8) & 255, bb = b & 255;
        return unchecked((int)0xFF000000) | ((int)(ar + (br - ar) * t) << 16) | ((int)(ag + (bg - ag) * t) << 8) | (int)(ab + (bb - ab) * t);
    }

    public static int[] Read(Bitmap bmp)
    {
        var d = bmp.LockBits(new Rectangle(0, 0, bmp.Width, bmp.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        var px = new int[bmp.Width * bmp.Height];
        Marshal.Copy(d.Scan0, px, 0, px.Length);
        bmp.UnlockBits(d);
        return px;
    }

    public static void Write(Bitmap bmp, int[] px)
    {
        var d = bmp.LockBits(new Rectangle(0, 0, bmp.Width, bmp.Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
        Marshal.Copy(px, 0, d.Scan0, px.Length);
        bmp.UnlockBits(d);
    }
}
'@

$src = [System.Drawing.Bitmap]::FromFile((Resolve-Path $Source))
$bmp = New-Object System.Drawing.Bitmap $src.Width, $src.Height, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
$g = [System.Drawing.Graphics]::FromImage($bmp); $g.DrawImage($src, 0, 0, $src.Width, $src.Height); $g.Dispose(); $src.Dispose()
if ($bmp.Width -ne 1536 -or $bmp.Height -ne 1024) { throw "A arte precisa ter 1536x1024 (tem $($bmp.Width)x$($bmp.Height))." }

$w = $bmp.Width
$px = [SkinCleaner]::Read($bmp)

# Barra: esvazia o preenchimento e apaga o "0%".
[SkinCleaner]::EmptyBar($px, $w, 210, 1000, 770, 812, 1100)
[SkinCleaner]::EraseText($px, $w, 1205, 774, 1285, 808, 90, 2)

# Textos de exemplo: (x0, y0, x1, y1).
$texts = @(
    @(495, 645, 1055, 695),   # BAIXANDO ATUALIZAÇÃO...
    @(228, 716, 345, 746),    # Arquivo: -
    @(1185, 716, 1305, 746),  # 0 B de 0 B
    @(326, 830, 470, 864),    # Velocidade: --
    @(698, 830, 890, 864),    # Tempo restante: --
    @(1088, 830, 1240, 864)   # Arquivos: 0 / 0
)
foreach ($t in $texts) { [SkinCleaner]::EraseText($px, $w, $t[0], $t[1], $t[2], $t[3], 70, 2) }
# O título tem brilho em volta das letras: o fundo ali é neblina lisa, refeita na vertical.
[SkinCleaner]::FillVertical($px, $w, 470, 636, 1080, 704, 40)
# Título do quadro de novidades: o launcher escreve no idioma escolhido (ou "Instalação").
[SkinCleaner]::FillHorizontal($px, $w, 1000, 122, 1460, 166, 12)
# Miolo da barra onde ficava o preenchimento: cor lisa da parte vazia.
[SkinCleaner]::FlatBar($px, $w, 224, 640, 777, 806, 1100)

[SkinCleaner]::Write($bmp, $px)
$out = Join-Path $PSScriptRoot '..\src\Dreamland.Launcher\skin.png'
$bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
"skin.png gerado: $(Resolve-Path $out)"
