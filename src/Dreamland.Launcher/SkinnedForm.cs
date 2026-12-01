using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Runtime.InteropServices;

namespace Dreamland.Launcher;

/// <summary>
/// Janela sem borda com a arte do ChaosAge (skin.png, embutida) de fundo. A arte traz a moldura, o
/// quadro de novidades, o trilho da barra e os ícones; textos, barra, porcentagem e botões são
/// desenhados por cima em tempo real. Todas as posições são dadas no quadro da arte
/// (<see cref="ArtWidth"/> x <see cref="ArtHeight"/>) e convertidas pela escala atual, então o
/// layout acompanha DPI e tamanho de tela. A arte limpa é gerada por tools/clean-skin.ps1.
/// </summary>
public abstract class SkinnedForm : Form
{
    public const int ArtWidth = 1536;
    public const int ArtHeight = 1024;

    // Tamanho da janela a 100% de zoom: 62,5% do quadro.
    private const float BaseScale = 0.625f;

    public static readonly Color Cream = Color.FromArgb(238, 226, 200);
    public static readonly Color Gold = Color.FromArgb(232, 184, 96);
    /// <summary>Fundo do quadro de novidades na arte: as caixas de texto usam esta cor para se fundir com ele.</summary>
    public static readonly Color PanelBack = Color.FromArgb(7, 7, 7);
    public static readonly Color DimText = Color.FromArgb(160, 150, 130);

    private static readonly Color DarkGold = Color.FromArgb(150, 110, 50);
    private static readonly Color DeepGold = Color.FromArgb(70, 52, 26);

    /// <summary>Ícones da fonte de símbolos do Windows (Segoe MDL2 Assets), nada embutido.</summary>
    protected const string IconFont = "Segoe MDL2 Assets";

    public static class Glyph
    {
        public const string Download = "";
        public const string Sync = "";
        public const string Settings = "";
        public const string Globe = "";
        public const string People = "";
        public const string Chat = "";
        public const string Play = "";
        public const string Megaphone = "";
        public const string Minimize = "";
        public const string Close = "";
    }

    // Regiões da arte (skin.png, 1536x1024).

    /// <summary>Botão principal (Jogar / Instalar), à direita do título de status.</summary>
    protected static readonly Rectangle PrimarySlot = new(1112, 642, 262, 58);

    /// <summary>Botão de configurações (só o ícone), ao lado do principal.</summary>
    protected static readonly Rectangle GearSlot = new(1386, 642, 58, 58);

    /// <summary>Miolo do quadro "Avisos / Novidades", à esquerda da barra de rolagem desenhada na arte.</summary>
    protected static readonly Rectangle NewsBox = new(972, 196, 478, 388);
    protected static readonly Rectangle PanelTitle = new(990, 120, 480, 48);
    protected static readonly Rectangle ScrollUpArrow = new(1458, 190, 32, 36);
    protected static readonly Rectangle ScrollDownArrow = new(1458, 530, 32, 38);

    private static readonly Rectangle StatusArea = new(420, 644, 684, 52);
    private static readonly Rectangle FileArea = new(232, 714, 620, 32);
    private static readonly Rectangle BytesArea = new(860, 714, 436, 32);
    private static readonly Rectangle ProgressInner = new(224, 777, 1086, 29);
    private static readonly Rectangle PercentArea = new(1176, 770, 124, 42);
    private static readonly Rectangle SpeedArea = new(334, 830, 340, 34);
    private static readonly Rectangle TimeArea = new(706, 830, 370, 34);
    private static readonly Rectangle FilesArea = new(1096, 830, 360, 34);

    /// <summary>Tudo que muda junto com o progresso: status, detalhes, barra, porcentagem e estatísticas.</summary>
    protected static readonly Rectangle ProgressArea = new(222, 640, 1240, 230);

    protected static readonly Rectangle VersionArea = new(52, 966, 400, 28);

    private static readonly Rectangle LanguageChip = new(1206, 30, 86, 42);

    private static readonly Lazy<Image?> Skin = new(LoadSkin);

    private readonly List<SkinButton> _buttons = [];
    private readonly SkinButton _minimize;
    private readonly SkinButton _close;
    private readonly SkinButton _language;
    private readonly string _shardName;
    private Bitmap? _background;
    private SkinButton? _hover;
    private SkinButton? _pressed;
    private float _scale = BaseScale;

    protected SkinnedForm(LauncherConfig config)
    {
        _shardName = config.ShardName;
        Text = $"{config.ShardName} Launcher";
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.CenterScreen;
        AutoScaleMode = AutoScaleMode.None;
        BackColor = Color.Black;
        DoubleBuffered = true;
        KeyPreview = true;
        Icon = Icon.ExtractAssociatedIcon(Environment.ProcessPath!);

        _minimize = AddButton(
            new SkinButton(new Rectangle(1300, 30, 58, 42), () => WindowState = FormWindowState.Minimized)
            {
                Icon = Glyph.Minimize, Style = SkinButtonStyle.Chrome
            }
        );
        _close = AddButton(new SkinButton(new Rectangle(1366, 30, 58, 42), Close) { Icon = Glyph.Close, Style = SkinButtonStyle.Chrome });
        _language = AddButton(new SkinButton(LanguageChip, () => { }) { OnClickAt = ShowLanguageMenu, Style = SkinButtonStyle.Chrome });
    }

    /// <summary>Chamar no fim do construtor da tela: os métodos virtuais de layout usam os campos dela.</summary>
    protected void InitializeSkin()
    {
        ApplyTexts();
        ApplyScale();
    }

    /// <summary>
    /// Aplica os textos do idioma atual aos botões e controles. Chamado na criação e a cada troca de idioma;
    /// quem sobrescreve deve chamar a base.
    /// </summary>
    protected virtual void ApplyTexts()
    {
        _minimize.Tooltip = L.Minimize;
        _close.Tooltip = L.Close;
        _language.Tooltip = L.LanguageMenu;
    }

    /// <summary>O jogador escolheu um idioma; a tela decide onde guardar a escolha.</summary>
    protected virtual void OnLanguageChosen(Language language)
    {
    }

    /// <summary>Links do shard (Site, Fórum, Discord) no menu de configurações; sem URL ficam de fora.</summary>
    protected void AddLinkItems(ContextMenuStrip menu, LauncherConfig config)
    {
        var links = new (string Name, string Url)[] { (L.Website, config.WebsiteUrl), (L.Forum, config.ForumUrl), ("Discord", config.DiscordUrl) };
        var any = false;
        foreach (var (name, url) in links)
        {
            if (url.Length == 0)
            {
                continue;
            }

            if (!any)
            {
                menu.Items.Add(new ToolStripSeparator());
                any = true;
            }

            menu.Items.Add(name, null, (_, _) => OpenUrl(url));
        }
    }

    /// <summary>Setas da barra de rolagem desenhada na arte: rolam a caixa de texto do quadro.</summary>
    protected void AddScrollArrows(Control box)
    {
        AddButton(new SkinButton(ScrollUpArrow, () => ScrollBox(box, false)) { Style = SkinButtonStyle.Invisible });
        AddButton(new SkinButton(ScrollDownArrow, () => ScrollBox(box, true)) { Style = SkinButtonStyle.Invisible });
    }

    private static void ScrollBox(Control box, bool down)
    {
        for (var i = 0; i < 3; i++)
        {
            SendMessage(box.Handle, 0x115 /* WM_VSCROLL */, down ? 1 /* SB_LINEDOWN */ : 0 /* SB_LINEUP */, 0);
        }
    }

    private void ShowLanguageMenu(Form owner, Rectangle buttonBounds)
    {
        var menu = CreateMenu();
        foreach (var language in L.All)
        {
            var item = new ToolStripMenuItem(L.NativeName(language)) { Checked = language == L.Current };
            item.Click += (_, _) => ChangeLanguage(language);
            menu.Items.Add(item);
        }

        menu.Closed += (_, _) => BeginInvoke(menu.Dispose);
        menu.Show(owner, new Point(buttonBounds.Left, buttonBounds.Bottom + 4));
    }

    /// <summary>Troca o idioma da tela inteira na hora, sem reabrir o launcher.</summary>
    protected void ChangeLanguage(Language language)
    {
        if (language == L.Current)
        {
            return;
        }

        L.Current = language;
        OnLanguageChosen(language);
        ApplyTexts();
        LayoutControls();
        RefreshBackground();
    }

    /// <summary>Submenu de idiomas para o menu de configurações.</summary>
    protected ToolStripMenuItem CreateLanguageMenuItem()
    {
        var root = new ToolStripMenuItem(L.LanguageMenu);
        foreach (var language in L.All)
        {
            var item = new ToolStripMenuItem(L.NativeName(language)) { Checked = language == L.Current };
            item.Click += (_, _) => ChangeLanguage(language);
            root.DropDownItems.Add(item);
        }

        root.DropDown.BackColor = Color.FromArgb(20, 18, 16);
        root.DropDown.ForeColor = Cream;
        return root;
    }

    protected void SetEnabled(SkinButton button, bool enabled)
    {
        if (button.Enabled != enabled)
        {
            button.Enabled = enabled;
            Invalidate(R(Rectangle.Inflate(button.Bounds, 2, 2)));
        }
    }

    /// <summary>Retângulo em pixels do quadro → pixels da janela.</summary>
    protected Rectangle R(int x, int y, int w, int h) => R(new Rectangle(x, y, w, h));

    protected Rectangle R(Rectangle art) => Rectangle.FromLTRB(
        (int)Math.Round(art.Left * _scale),
        (int)Math.Round(art.Top * _scale),
        (int)Math.Round(art.Right * _scale),
        (int)Math.Round(art.Bottom * _scale)
    );

    /// <summary>Fonte com tamanho em pixels do quadro.</summary>
    protected Font ArtFont(float artPixels, FontStyle style = FontStyle.Regular, string family = "Palatino Linotype") =>
        new(family, Math.Max(6f, artPixels * _scale), style, GraphicsUnit.Pixel);

    protected SkinButton AddButton(SkinButton button)
    {
        _buttons.Add(button);
        return button;
    }

    /// <summary>Partes fixas próprias da tela (ex.: título do painel), desenhadas uma vez no fundo.</summary>
    protected virtual void PaintBackground(Graphics g)
    {
    }

    /// <summary>Partes que mudam (progresso, status). Chamado a cada repintura.</summary>
    protected virtual void PaintDynamic(Graphics g)
    {
    }

    /// <summary>Reposiciona os controles reais (caixas de texto etc.) depois de mudar a escala.</summary>
    protected virtual void LayoutControls()
    {
    }

    protected void InvalidateArt(Rectangle art) => Invalidate(R(Rectangle.Inflate(art, 2, 2)));

    /// <summary>Título do quadro da direita ("Avisos / Novidades", "Instalação"), centralizado como na arte.</summary>
    protected void PaintPanelTitle(Graphics g, string title)
    {
        var rect = R(PanelTitle);
        var text = title.ToUpper(L.Culture);
        using var font = FitFont(g, text, 36f, 22f, rect.Width, FontStyle.Bold);
        DrawShadowText(g, text, font, Gold, rect, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
    }

    /// <summary>Linha de status, detalhes, barra, porcentagem e estatísticas, nos lugares da arte.</summary>
    protected void PaintProgress(Graphics g, ProgressView view)
    {
        var statusRect = R(StatusArea);
        using (var font = FitFont(g, view.Status, 36f, 20f, statusRect.Width))
        {
            DrawShadowText(g, view.Status, font, view.StatusColor, statusRect, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        }

        using (var small = ArtFont(22f))
        {
            if (view.Left.Length > 0)
            {
                DrawShadowText(g, view.Left, small, Cream, R(FileArea), TextFormatFlags.Left | TextFormatFlags.VerticalCenter);
            }

            if (view.Right.Length > 0)
            {
                DrawShadowText(g, view.Right, small, Cream, R(BytesArea), TextFormatFlags.Right | TextFormatFlags.VerticalCenter);
            }
        }

        // Estatísticas ao lado dos ícones da arte (download, relógio, arquivos).
        if (view.ShowStats)
        {
            using var stats = ArtFont(23f);
            DrawShadowText(g, $"{L.SpeedLabel}: {view.Speed}", stats, Cream, R(SpeedArea), TextFormatFlags.Left | TextFormatFlags.VerticalCenter);
            DrawShadowText(g, $"{L.TimeLeftLabel}: {view.TimeLeft}", stats, Cream, R(TimeArea), TextFormatFlags.Left | TextFormatFlags.VerticalCenter);
            DrawShadowText(g, $"{L.FilesLabel}: {view.Files}", stats, Cream, R(FilesArea), TextFormatFlags.Left | TextFormatFlags.VerticalCenter);
        }

        if (view.Fraction is not { } f)
        {
            return;
        }

        f = Math.Clamp(f, 0f, 1f);
        var inner = R(ProgressInner);
        var width = (int)(inner.Width * f);
        if (width >= 2)
        {
            var fill = new Rectangle(inner.X, inner.Y, Math.Max(width, inner.Height), inner.Height);
            using var path = Rounded(fill, inner.Height / 2);
            using var brush = new LinearGradientBrush(fill, Color.FromArgb(255, 226, 120), Color.FromArgb(214, 140, 18), LinearGradientMode.Vertical);
            g.FillPath(brush, path);

            // Listras diagonais, como na arte.
            var state = g.Save();
            g.SetClip(path);
            using (var stripes = new HatchBrush(HatchStyle.WideUpwardDiagonal, Color.FromArgb(46, 120, 60, 0), Color.Transparent))
            {
                g.RenderingOrigin = inner.Location;
                g.FillPath(stripes, path);
            }

            g.Restore(state);
            using var pen = new Pen(Color.FromArgb(150, 255, 240, 190), 1f);
            g.DrawPath(pen, path);
        }

        using var percentFont = ArtFont(34f);
        DrawShadowText(g, $"{(int)(f * 100)}%", percentFont, Color.White, R(PercentArea), TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
    }

    protected void PaintVersion(Graphics g, string text)
    {
        using var font = ArtFont(19f);
        DrawShadowText(g, text, font, DimText, R(VersionArea), TextFormatFlags.Left | TextFormatFlags.VerticalCenter);
    }

    private static GraphicsPath Rounded(Rectangle r, int radius)
    {
        var path = new GraphicsPath();
        var d = Math.Max(1, Math.Min(radius * 2, Math.Min(r.Width, r.Height)));
        path.AddArc(r.Left, r.Top, d, d, 180, 90);
        path.AddArc(r.Right - d, r.Top, d, d, 270, 90);
        path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        path.AddArc(r.Left, r.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }

    protected static void DrawShadowText(Graphics g, string text, Font font, Color color, Rectangle bounds, TextFormatFlags flags)
    {
        flags |= TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis;
        var shadow = bounds;
        shadow.Offset(1, 1);
        TextRenderer.DrawText(g, text, font, shadow, Color.FromArgb(0, 0, 0), flags);
        TextRenderer.DrawText(g, text, font, bounds, color, flags);
    }

    /// <summary>A fonte no maior tamanho (entre os dois dados) em que o texto cabe na largura.</summary>
    private Font FitFont(Graphics g, string text, float artPixels, float minArtPixels, int width, FontStyle style = FontStyle.Regular)
    {
        for (var size = artPixels; size > minArtPixels; size -= 1f)
        {
            var font = ArtFont(size, style);
            // Mesmas flags do DrawShadowText: com outras, a medida ignora o recuo e o texto sai cortado.
            if (TextRenderer.MeasureText(g, text, font, Size.Empty, TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine).Width <= width)
            {
                return font;
            }

            font.Dispose();
        }

        return ArtFont(minArtPixels, style);
    }

    private void ApplyScale()
    {
        // Cabe na tela mesmo em notebooks pequenos com zoom alto.
        var dpiScale = DeviceDpi / 96f;
        var area = Screen.FromPoint(Cursor.Position).WorkingArea;
        var fit = Math.Min(area.Width * 0.96f / ArtWidth, area.Height * 0.96f / ArtHeight);
        _scale = Math.Min(BaseScale * dpiScale, fit);

        ClientSize = new Size((int)Math.Round(ArtWidth * _scale), (int)Math.Round(ArtHeight * _scale));
        RebuildBackground();
        LayoutControls();
        Invalidate();
    }

    protected override void OnDpiChanged(DpiChangedEventArgs e)
    {
        base.OnDpiChanged(e);
        ApplyScale();
    }

    private void RebuildBackground()
    {
        var size = ClientSize;
        if (size.Width <= 0 || size.Height <= 0)
        {
            return;
        }

        var bmp = new Bitmap(size.Width, size.Height);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
            PaintChrome(g, size);
            PaintBackground(g);
        }

        _background?.Dispose();
        _background = bmp;
    }

    /// <summary>A arte do launcher, esticada para o tamanho atual da janela.</summary>
    private static void PaintChrome(Graphics g, Size size)
    {
        if (Skin.Value is { } skin)
        {
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.HighQuality;
            g.DrawImage(skin, new Rectangle(Point.Empty, size));
            return;
        }

        // Sem a arte (build sem skin.png): fundo escuro liso, o resto da tela continua funcionando.
        g.Clear(Color.FromArgb(12, 10, 8));
    }

    private static Image? LoadSkin()
    {
        using var stream = typeof(SkinnedForm).Assembly.GetManifestResourceStream("skin.png");
        if (stream == null)
        {
            Log.Warn("skin.png não está embutido no launcher; usando fundo liso.");
            return null;
        }

        // Copia para a memória: Image.FromStream exige o stream aberto enquanto a imagem existir.
        using var copy = Image.FromStream(stream);
        return new Bitmap(copy);
    }

    /// <summary>Para mudanças que afetam o fundo (ex.: idioma): refaz o fundo.</summary>
    protected void RefreshBackground()
    {
        RebuildBackground();
        Invalidate();
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        if (_background != null)
        {
            e.Graphics.DrawImageUnscaled(_background, 0, 0);
        }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;

        foreach (var button in _buttons)
        {
            if (button.Visible)
            {
                PaintButton(g, button);
            }
        }

        PaintDynamic(g);
    }

    private void PaintButton(Graphics g, SkinButton button)
    {
        var rect = R(button.Bounds);
        var hovered = button == _hover && button.Enabled;
        var pressed = hovered && button == _pressed;

        if (button == _language)
        {
            PaintLanguageChip(g, hovered);
            return;
        }

        if (button.Style == SkinButtonStyle.Invisible)
        {
            // A seta já está na arte: só um brilho ao passar o mouse.
            if (hovered)
            {
                using var path = Rounded(rect, (int)(6 * _scale));
                using var glow = new SolidBrush(Color.FromArgb(pressed ? 90 : 50, Gold));
                g.FillPath(glow, path);
            }

            return;
        }

        if (button.Style == SkinButtonStyle.Chrome)
        {
            using var path = Rounded(rect, (int)(8 * _scale));
            var isClose = button == _close;
            var fillColor = hovered ? (isClose ? Color.FromArgb(150, 40, 30) : Color.FromArgb(70, 52, 26)) : Color.FromArgb(200, 22, 18, 14);
            using var fill = new SolidBrush(fillColor);
            using var pen = new Pen(DarkGold, Math.Max(1f, 2f * _scale));
            g.FillPath(fill, path);
            g.DrawPath(pen, path);
            using var glyphFont = ArtFont(20f, FontStyle.Regular, IconFont);
            DrawShadowText(g, button.Icon ?? "", glyphFont, Cream, rect, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
            return;
        }

        var primary = button.Style == SkinButtonStyle.Primary;
        using (var path = Rounded(rect, (int)(10 * _scale)))
        {
            Brush fill = primary
                ? new LinearGradientBrush(rect, Color.FromArgb(168, 118, 44), Color.FromArgb(92, 60, 20), LinearGradientMode.Vertical)
                : new LinearGradientBrush(rect, Color.FromArgb(34, 30, 26), Color.FromArgb(20, 18, 16), LinearGradientMode.Vertical);
            using (fill)
            {
                g.FillPath(fill, path);
            }

            if (hovered)
            {
                using var glow = new SolidBrush(Color.FromArgb(pressed ? 70 : 40, Gold));
                g.FillPath(glow, path);
            }

            using var pen = new Pen(hovered || primary ? Gold : DeepGold, Math.Max(1f, (hovered ? 2f : 1.5f) * _scale));
            g.DrawPath(pen, path);
        }

        var color = button.Enabled ? Cream : Color.FromArgb(110, 104, 92);
        if (button.Icon != null)
        {
            using var iconFont = ArtFont(28f, FontStyle.Regular, IconFont);
            // Sem texto (ex.: engrenagem), o ícone fica no centro do botão.
            var iconRect = button.Label == null ? rect : R(button.Bounds.Left + 14, button.Bounds.Top, 60, button.Bounds.Height);
            var iconColor = !button.Enabled ? color : primary ? Cream : Gold;
            DrawShadowText(g, button.Icon, iconFont, iconColor, iconRect, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        }

        if (button.Label != null)
        {
            var textRect = R(button.Bounds.Left + 80, button.Bounds.Top, button.Bounds.Width - 94, button.Bounds.Height);
            using var font = FitFont(g, button.Label, 27f, 19f, textRect.Width, primary ? FontStyle.Bold : FontStyle.Regular);
            DrawShadowText(g, button.Label, font, color, textRect, TextFormatFlags.Left | TextFormatFlags.VerticalCenter);
        }
    }

    private void PaintLanguageChip(Graphics g, bool hovered)
    {
        var rect = R(LanguageChip);
        using (var path = Rounded(rect, Math.Max(2, (int)(8 * _scale))))
        {
            using var fill = new SolidBrush(hovered ? Color.FromArgb(70, 52, 26) : Color.FromArgb(200, 22, 18, 14));
            using var pen = new Pen(DarkGold, Math.Max(1f, 2f * _scale));
            g.FillPath(fill, path);
            g.DrawPath(pen, path);
        }

        using var font = ArtFont(24f, FontStyle.Bold, "Segoe UI");
        DrawShadowText(g, $"{L.Code(L.Current).ToUpperInvariant()} ▾", font, Gold, rect, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
    }

    private SkinButton? HitTest(Point client)
    {
        for (var i = _buttons.Count - 1; i >= 0; i--)
        {
            var b = _buttons[i];
            if (b.Visible && R(b.Bounds).Contains(client))
            {
                return b;
            }
        }

        return null;
    }

    private readonly ToolTip _tooltip = new();

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        var hit = HitTest(e.Location);
        if (hit == _hover)
        {
            return;
        }

        if (_hover != null)
        {
            Invalidate(R(Rectangle.Inflate(_hover.Bounds, 2, 2)));
        }

        _hover = hit;
        Cursor = hit is { Enabled: true } ? Cursors.Hand : Cursors.Default;
        _tooltip.SetToolTip(this, hit?.Tooltip);

        if (hit != null)
        {
            Invalidate(R(Rectangle.Inflate(hit.Bounds, 2, 2)));
        }
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        base.OnMouseLeave(e);
        if (_hover != null)
        {
            Invalidate(R(Rectangle.Inflate(_hover.Bounds, 2, 2)));
            _hover = null;
            Cursor = Cursors.Default;
        }
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button != MouseButtons.Left)
        {
            return;
        }

        var hit = HitTest(e.Location);
        if (hit == null)
        {
            // Sem barra de título: arrastar por qualquer parte vazia move a janela.
            ReleaseCapture();
            SendMessage(Handle, 0xA1 /* WM_NCLBUTTONDOWN */, 2 /* HTCAPTION */, 0);
            return;
        }

        _pressed = hit;
        Invalidate(R(Rectangle.Inflate(hit.Bounds, 2, 2)));
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        var pressed = _pressed;
        _pressed = null;
        if (pressed == null)
        {
            return;
        }

        Invalidate(R(Rectangle.Inflate(pressed.Bounds, 2, 2)));
        if (pressed.Enabled && HitTest(e.Location) == pressed)
        {
            pressed.Click(this, R(pressed.Bounds));
        }
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        _background?.Dispose();
        _tooltip.Dispose();
        base.OnFormClosed(e);
    }

    /// <summary>Abre um link no navegador padrão (só http/https).</summary>
    protected void OpenUrl(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || uri.Scheme is not ("http" or "https"))
        {
            return;
        }

        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true });
        }
        catch (Exception ex)
        {
            Log.Warn($"Não foi possível abrir o link {uri}: {ex.Message}");
        }
    }

    /// <summary>Menu escuro com destaque dourado, no estilo da janela.</summary>
    protected ContextMenuStrip CreateMenu()
    {
        var menu = new ContextMenuStrip
        {
            Renderer = new ToolStripProfessionalRenderer(new MenuColors()),
            BackColor = Color.FromArgb(20, 18, 16),
            ForeColor = Cream,
            Font = ArtFont(24f),
            ShowImageMargin = false,
            ShowCheckMargin = true
        };
        return menu;
    }

    [DllImport("user32.dll")]
    private static extern bool ReleaseCapture();

    [DllImport("user32.dll")]
    private static extern IntPtr SendMessage(IntPtr hWnd, int msg, int wParam, int lParam);

    private sealed class MenuColors : ProfessionalColorTable
    {
        private static readonly Color Back = Color.FromArgb(20, 18, 16);
        private static readonly Color Hover = Color.FromArgb(90, 60, 18);
        private static readonly Color Edge = Color.FromArgb(150, 110, 50);

        public override Color ToolStripDropDownBackground => Back;
        public override Color ImageMarginGradientBegin => Back;
        public override Color ImageMarginGradientMiddle => Back;
        public override Color ImageMarginGradientEnd => Back;
        public override Color MenuBorder => Edge;
        public override Color MenuItemBorder => Edge;
        public override Color MenuItemSelected => Hover;
        public override Color MenuItemSelectedGradientBegin => Hover;
        public override Color MenuItemSelectedGradientEnd => Hover;
        public override Color SeparatorDark => Edge;
        public override Color SeparatorLight => Back;
        public override Color CheckBackground => Hover;
        public override Color CheckSelectedBackground => Hover;
        public override Color CheckPressedBackground => Hover;
    }
}

public enum SkinButtonStyle
{
    /// <summary>Botão escuro do menu lateral.</summary>
    Menu,

    /// <summary>Botão dourado do menu lateral (a ação principal da tela).</summary>
    Primary,

    /// <summary>Botões pequenos do topo (minimizar, fechar, idioma).</summary>
    Chrome,

    /// <summary>Área clicável sobre um desenho da própria arte (setas da barra de rolagem).</summary>
    Invisible
}

/// <summary>O que a área de progresso mostra agora.</summary>
/// <param name="Status">Título centralizado (ex.: "Baixando atualização...").</param>
/// <param name="Left">Texto à esquerda, acima da barra (ex.: "Arquivo: anim.mul").</param>
/// <param name="Right">Texto à direita, acima da barra (ex.: "12 MB de 300 MB").</param>
/// <param name="Fraction">0..1, ou null para barra vazia e sem porcentagem.</param>
public sealed record ProgressView(
    string Status,
    Color StatusColor,
    string Left = "",
    string Right = "",
    float? Fraction = null,
    bool ShowStats = false,
    string Speed = "--",
    string TimeLeft = "--",
    string Files = "0 / 0"
);

/// <summary>Área clicável desenhada pela janela: ícone (glifo do Windows) e texto.</summary>
public sealed class SkinButton(Rectangle bounds, Action onClick)
{
    public Rectangle Bounds { get; } = bounds;

    public bool Enabled { get; set; } = true;

    public bool Visible { get; set; } = true;

    public string? Tooltip { get; set; }

    public string? Label { get; set; }

    /// <summary>Glifo da fonte <see cref="SkinnedForm.IconFont"/>.</summary>
    public string? Icon { get; set; }

    public SkinButtonStyle Style { get; init; } = SkinButtonStyle.Menu;

    /// <summary>Recebe a janela e a área do botão na tela (para abrir menus embaixo dele).</summary>
    public Action<Form, Rectangle>? OnClickAt { get; init; }

    public void Click(Form form, Rectangle screenBounds)
    {
        if (OnClickAt != null)
        {
            OnClickAt(form, screenBounds);
        }
        else
        {
            onClick();
        }
    }
}
