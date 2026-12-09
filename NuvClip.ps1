# NuvClip - Windows 10/11, sem dependencias externas
$ErrorActionPreference = 'Stop'
$env:NUVCLIP_HOME = $PSScriptRoot
try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $source = @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Diagnostics;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Threading;
using System.Collections.Generic;
using System.Windows.Forms;

public static class NuvClipEntry {
    private static Mutex mutex;
    public static void Start() {
        bool created;
        mutex = new Mutex(true, @"Local\NuvClip_Desktop_App", out created);
        if (!created) return;
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new NuvClipContext());
        GC.KeepAlive(mutex);
    }
}

internal sealed class NuvClipContext : ApplicationContext {
    private readonly CaptureWindow window;
    private readonly NotifyIcon tray;
    private readonly System.Windows.Forms.Timer timer;
    private readonly KeyboardHook hook;
    private bool pending;

    public NuvClipContext() {
        Icon nuvClipIcon = null;
        string appHome = Environment.GetEnvironmentVariable("NUVCLIP_HOME");
        if (!String.IsNullOrEmpty(appHome)) {
            string iconPath = Path.Combine(appHome, "NuvClip.ico");
            if (File.Exists(iconPath)) nuvClipIcon = new Icon(iconPath);
        }
        window = new CaptureWindow(delegate(string fileName) {
            if (tray != null) tray.ShowBalloonTip(2600, "Recorte salvo", "Seu recorte foi salvo na pasta Prints.", ToolTipIcon.Info);
        }, nuvClipIcon);
        if (nuvClipIcon != null) window.Icon = (Icon)nuvClipIcon.Clone();
        timer = new System.Windows.Forms.Timer();
        timer.Interval = 140;
        timer.Tick += Capture;
        ContextMenuStrip menu = new ContextMenuStrip();
        ToolStripMenuItem open = new ToolStripMenuItem("Abrir NuvClip");
        open.Click += delegate { window.ShowExisting(); };
        ToolStripMenuItem info = new ToolStripMenuItem("Como usar");
        info.Click += delegate {
            MessageBox.Show("Pressione PRINT SCREEN para capturar a tela.\nArraste o mouse sobre a imagem para marcar um retângulo.\nClique em Salvar recorte ou Excluir.", "NuvClip", MessageBoxButtons.OK, MessageBoxIcon.Information);
        };
        ToolStripMenuItem quit = new ToolStripMenuItem("Sair");
        quit.Click += delegate { ExitApp(); };
        menu.Items.Add(open); menu.Items.Add(info); menu.Items.Add(new ToolStripSeparator()); menu.Items.Add(quit);
        tray = new NotifyIcon();
        tray.Icon = nuvClipIcon != null ? (Icon)nuvClipIcon.Clone() : SystemIcons.Application;
        if (nuvClipIcon != null) nuvClipIcon.Dispose();
        tray.Text = "NuvClip - Print Screen";
        tray.ContextMenuStrip = menu;
        tray.Visible = true;
        tray.DoubleClick += delegate { window.ShowExisting(); };
        hook = new KeyboardHook(OnPrint);
        tray.ShowBalloonTip(2000, "NuvClip ativo", "Pressione PRINT SCREEN para capturar a tela.", ToolTipIcon.Info);
    }

    private void OnPrint() {
        if (pending) return;
        pending = true;
        window.HideForCapture();
        timer.Stop();
        timer.Start();
    }

    private void Capture(object sender, EventArgs e) {
        timer.Stop();
        try {
            Rectangle bounds = SystemInformation.VirtualScreen;
            if (bounds.Width < 1 || bounds.Height < 1) throw new InvalidOperationException("Área de tela inválida.");
            Bitmap shot = new Bitmap(bounds.Width, bounds.Height, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(shot))
                g.CopyFromScreen(bounds.Left, bounds.Top, 0, 0, bounds.Size, CopyPixelOperation.SourceCopy);
            window.ShowCapture(shot);
        } catch (Exception ex) {
            MessageBox.Show("Não foi possível capturar a tela.\n\n" + ex.Message, "NuvClip", MessageBoxButtons.OK, MessageBoxIcon.Error);
        } finally { pending = false; }
    }

    private void ExitApp() {
        tray.Visible = false;
        tray.Dispose();
        timer.Stop(); timer.Dispose();
        hook.Dispose();
        window.AllowClose = true;
        window.Close();
        ExitThread();
    }
}

internal sealed class KeyboardHook : IDisposable {
    private const int WH_KEYBOARD_LL = 13, VK_SNAPSHOT = 0x2C;
    private const int WM_KEYDOWN = 0x0100, WM_KEYUP = 0x0101, WM_SYSKEYDOWN = 0x0104, WM_SYSKEYUP = 0x0105;
    private readonly Action pressed;
    private readonly LowLevelKeyboardProc callback;
    private IntPtr handle;
    private delegate IntPtr LowLevelKeyboardProc(int code, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll", SetLastError=true)] private static extern IntPtr SetWindowsHookEx(int id, LowLevelKeyboardProc proc, IntPtr module, uint thread);
    [DllImport("user32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] private static extern bool UnhookWindowsHookEx(IntPtr hook);
    [DllImport("user32.dll")] private static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr wParam, IntPtr lParam);
    [DllImport("kernel32.dll", CharSet=CharSet.Auto, SetLastError=true)] private static extern IntPtr GetModuleHandle(string name);

    public KeyboardHook(Action action) {
        pressed = action; callback = Hook;
        using (Process p = Process.GetCurrentProcess())
        using (ProcessModule m = p.MainModule)
            handle = SetWindowsHookEx(WH_KEYBOARD_LL, callback, GetModuleHandle(m.ModuleName), 0);
        if (handle == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error(), "Falha ao ativar o atalho Print Screen.");
    }

    private IntPtr Hook(int code, IntPtr message, IntPtr data) {
        if (code >= 0) {
            int msg = message.ToInt32();
            if (msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN || msg == WM_KEYUP || msg == WM_SYSKEYUP) {
                if (Marshal.ReadInt32(data) == VK_SNAPSHOT) {
                    if (msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN) { try { pressed(); } catch { } }
                    return new IntPtr(1);
                }
            }
        }
        return CallNextHookEx(handle, code, message, data);
    }

    public void Dispose() {
        if (handle != IntPtr.Zero) { UnhookWindowsHookEx(handle); handle = IntPtr.Zero; }
        GC.KeepAlive(callback);
    }
}

internal sealed class CaptureWindow : Form {
    private CropPictureBox preview;
    private Button saveButton, deleteButton, closeButton;
    private CheckBox autoSaveCheckBox;
    private Label status;
    private readonly Action<string> onSaved;
    private Panel header;
    private Panel footer;
    private Label emptyState;
    private Panel sidebar;
    private Label workflowHeading;
    private Panel flowContent;
    private Panel galleryPanel;
    private Label galleryCount;
    private int galleryTotalFiles;
    private int galleryVisibleCount;
    private FlowLayoutPanel recentGallery;
    private CheckBox selectAllCaptures;
    private Button deleteSelectedCaptures;
    private Label shortcutHeading, shortcutKey, sideFooter;
    private readonly List<CheckBox> recentChecks = new List<CheckBox>();
    private bool updatingGallery;
    private bool flowExpanded = true;
    private bool allowClose;
    private bool autoSaveEnabled = true;
    public bool AllowClose { get { return allowClose; } set { allowClose = value; } }

    [DllImport("uxtheme.dll", CharSet=CharSet.Unicode)]
    private static extern int SetWindowTheme(IntPtr hwnd, string subAppName, string subIdList);

    private static GraphicsPath RoundedRectangle(Rectangle bounds, int radius) {
        GraphicsPath path = new GraphicsPath();
        int diameter = Math.Max(2,radius*2);
        int d = Math.Min(diameter,Math.Min(bounds.Width,bounds.Height));
        path.AddArc(bounds.Left,bounds.Top,d,d,180,90);
        path.AddArc(bounds.Right-d,bounds.Top,d,d,270,90);
        path.AddArc(bounds.Right-d,bounds.Bottom-d,d,d,0,90);
        path.AddArc(bounds.Left,bounds.Bottom-d,d,d,90,90);
        path.CloseFigure();
        return path;
    }

    private void StyleSidebarCheckBox(CheckBox check) {
        if (check == null) return;
        check.FlatStyle = FlatStyle.Flat;
        check.UseVisualStyleBackColor = false;
        check.Cursor = Cursors.Hand;
        check.ForeColor = Color.FromArgb(214,228,244);
        check.BackColor = check.Parent != null ? check.Parent.BackColor : Color.FromArgb(12,20,34);
        check.FlatAppearance.BorderSize = 0;
        check.FlatAppearance.MouseOverBackColor = Color.FromArgb(29,47,70);
        check.FlatAppearance.CheckedBackColor = Color.FromArgb(31,78,116);
        check.CheckAlign = ContentAlignment.MiddleLeft;
        check.TextAlign = ContentAlignment.MiddleLeft;
    }

    private void ScrollRecentGallery(object sender, MouseEventArgs e) {
        if (recentGallery == null || e.Delta == 0) return;
        try {
            ScrollProperties scroll = recentGallery.VerticalScroll;
            if (!scroll.Visible) return;
            int maximum = Math.Max(scroll.Minimum,scroll.Maximum-scroll.LargeChange+1);
            int next = Math.Max(scroll.Minimum,Math.Min(maximum,
                scroll.Value-(e.Delta/120)*54));
            scroll.Value = next;
            recentGallery.PerformLayout();
        } catch { }
    }

    private void WireGalleryWheel(Control control) {
        if (control == null) return;
        control.MouseWheel += ScrollRecentGallery;
        foreach (Control child in control.Controls) WireGalleryWheel(child);
    }

    public CaptureWindow(Action<string> notifySaved, Icon brandIcon) {
        onSaved = notifySaved;
        Text = "NuvClip";
        StartPosition = FormStartPosition.CenterScreen;
        Size = new Size(1120, 780);
        MinimumSize = new Size(800, 560);
        BackColor = Color.FromArgb(5, 10, 24);
        ForeColor = Color.FromArgb(240, 247, 255);
        Font = new Font("Segoe UI", 9F);
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer, true);

        BuildProfessionalInterface(brandIcon);

        VisibleChanged += delegate {
            if (Visible) {
                header.Invalidate();
                footer.Invalidate();
            }
        };
        FormClosing += delegate(object s, FormClosingEventArgs e) {
            if (!allowClose) { e.Cancel=true; Hide(); }
        };
    }

    private void BuildProfessionalInterface(Icon brandIcon) {
        Size = new Size(1320, 840);
        MinimumSize = new Size(1080, 680);
        BackColor = Color.FromArgb(11, 17, 29);
        ForeColor = Color.FromArgb(38, 52, 69);
        Font = new Font("Segoe UI", 9F);

        // Top identity bar: logo directly beside the product name.
        header = new Panel { Dock=DockStyle.Top, Height=76, BackColor=Color.FromArgb(27, 42, 60) };
        PictureBox logo = new PictureBox {
            Size=new Size(46,46), Location=new Point(22,15),
            SizeMode=PictureBoxSizeMode.Zoom, BackColor=Color.Transparent
        };
        if (brandIcon != null) logo.Image = brandIcon.ToBitmap();
        Label brand = new Label {
            Text="NuvClip", AutoSize=true, Location=new Point(80,13),
            Font=new Font("Segoe UI",21F,FontStyle.Bold),
            ForeColor=Color.FromArgb(249,252,255), BackColor=Color.Transparent
        };
        Label brandSub = new Label {
            Text="SEU PRINT, SEM NOVELA.", AutoSize=true, Location=new Point(83,44),
            Font=new Font("Segoe UI",7.5F,FontStyle.Bold),
            ForeColor=Color.FromArgb(163,187,211), BackColor=Color.Transparent
        };
        Panel topStatusDot = new Panel {
            Size=new Size(8,8), Location=new Point(0,34),
            BackColor=Color.FromArgb(76,190,139), Anchor=AnchorStyles.Top|AnchorStyles.Right
        };
        Label topStatus = new Label {
            Text="ATALHO PRINT SCREEN ATIVO", AutoSize=false,
            Size=new Size(210,25), Location=new Point(0,25),
            Anchor=AnchorStyles.Top|AnchorStyles.Right,
            TextAlign=ContentAlignment.MiddleRight,
            Font=new Font("Segoe UI",8F,FontStyle.Bold),
            ForeColor=Color.FromArgb(194,209,224), BackColor=Color.Transparent
        };
        header.Controls.Add(logo);
        header.Controls.Add(brand);
        header.Controls.Add(brandSub);
        header.Controls.Add(topStatusDot);
        header.Controls.Add(topStatus);
        header.Resize += delegate {
            topStatus.Location = new Point(header.Width-254,25);
            topStatusDot.Location = new Point(header.Width-269,34);
        };

        // Left sidebar: collapsible workflow followed by a recent-captures gallery.
        sidebar = new Panel {
            Dock=DockStyle.Left, Width=276, BackColor=Color.FromArgb(16,24,39)
        };
        sidebar.Paint += delegate(object sender, PaintEventArgs e) {
            using (Pen border = new Pen(Color.FromArgb(42,57,76),1F))
                e.Graphics.DrawLine(border,sidebar.Width-1,0,sidebar.Width-1,sidebar.Height);
        };
        Label toolsHeading = new Label {
            Text="FERRAMENTAS", AutoSize=false, Size=new Size(230,20),
            Location=new Point(22,27), Font=new Font("Segoe UI",8F,FontStyle.Bold),
            ForeColor=Color.FromArgb(125,143,163)
        };
        Panel selectedTool = new Panel {
            Location=new Point(14,58), Size=new Size(248,66),
            BackColor=Color.FromArgb(20,34,53)
        };
        Panel selectedMarker = new Panel {
            Location=new Point(0,0), Size=new Size(3,66),
            BackColor=Color.FromArgb(45,124,183)
        };
        Label selectedTitle = new Label {
            Text="RECORTE", AutoSize=false, Size=new Size(148,22),
            Location=new Point(16,10), Font=new Font("Segoe UI",9F,FontStyle.Bold),
            ForeColor=Color.FromArgb(39,96,145)
        };
        Label selectedSub = new Label {
            Text="Seleção retangular", AutoSize=false, Size=new Size(150,20),
            Location=new Point(16,32), Font=new Font("Segoe UI",8.5F),
            ForeColor=Color.FromArgb(85,107,132)
        };
        selectedTool.Paint += delegate(object sender, PaintEventArgs e) {
            Rectangle r=selectedTool.ClientRectangle;
            r.Width-=1; r.Height-=1;
            using (Pen edge=new Pen(Color.FromArgb(42,68,99),1F))
            using (GraphicsPath shape=RoundedRectangle(r,9))
                e.Graphics.DrawPath(edge,shape);
        };
        selectedTool.Controls.Add(selectedMarker);
        selectedTool.Controls.Add(selectedTitle);
        selectedTool.Controls.Add(selectedSub);

        workflowHeading = new Label {
            Text="FLUXO DE CAPTURA   ▾", AutoSize=false, Size=new Size(248,26),
            Location=new Point(14,146), Font=new Font("Segoe UI",8F,FontStyle.Bold),
            ForeColor=Color.FromArgb(125,143,163), Cursor=Cursors.Hand,
            TextAlign=ContentAlignment.MiddleLeft
        };
        workflowHeading.Click += delegate { ToggleFlow(); };
        workflowHeading.MouseEnter += delegate { workflowHeading.ForeColor=Color.FromArgb(112,205,245); };
        workflowHeading.MouseLeave += delegate { workflowHeading.ForeColor=Color.FromArgb(129,151,176); };

        flowContent = new Panel {
            Location=new Point(14,178), Size=new Size(248,184),
            BackColor=Color.FromArgb(16,27,44), Padding=new Padding(2)
        };
        flowContent.Paint += delegate(object sender, PaintEventArgs e) {
            Rectangle r=flowContent.ClientRectangle;
            r.Width-=1; r.Height-=1;
            using (Pen edge=new Pen(Color.FromArgb(39,58,82),1F))
            using (GraphicsPath shape=RoundedRectangle(r,10))
                e.Graphics.DrawPath(edge,shape);
        };
        Label stepOneNumber = new Label {
            Text="01", AutoSize=false, Size=new Size(30,25), Location=new Point(12,8),
            Font=new Font("Segoe UI",9F,FontStyle.Bold), ForeColor=Color.FromArgb(49,124,181)
        };
        Label stepOneText = new Label {
            Text="Capturar tela", AutoSize=false, Size=new Size(180,20), Location=new Point(48,8),
            Font=new Font("Segoe UI",9F,FontStyle.Bold), ForeColor=Color.FromArgb(44,59,77)
        };
        Label stepOneHint = new Label {
            Text="Pressione Print Screen", AutoSize=false, Size=new Size(180,20), Location=new Point(48,30),
            Font=new Font("Segoe UI",8F), ForeColor=Color.FromArgb(117,133,152)
        };
        Label stepTwoNumber = new Label {
            Text="02", AutoSize=false, Size=new Size(30,25), Location=new Point(12,66),
            Font=new Font("Segoe UI",9F,FontStyle.Bold), ForeColor=Color.FromArgb(49,124,181)
        };
        Label stepTwoText = new Label {
            Text="Selecionar área", AutoSize=false, Size=new Size(180,20), Location=new Point(48,66),
            Font=new Font("Segoe UI",9F,FontStyle.Bold), ForeColor=Color.FromArgb(44,59,77)
        };
        Label stepTwoHint = new Label {
            Text="Arraste para delimitar", AutoSize=false, Size=new Size(180,20), Location=new Point(48,88),
            Font=new Font("Segoe UI",8F), ForeColor=Color.FromArgb(117,133,152)
        };
        Label stepThreeNumber = new Label {
            Text="03", AutoSize=false, Size=new Size(30,25), Location=new Point(12,124),
            Font=new Font("Segoe UI",9F,FontStyle.Bold), ForeColor=Color.FromArgb(49,124,181)
        };
        Label stepThreeText = new Label {
            Text="Finalizar", AutoSize=false, Size=new Size(180,20), Location=new Point(48,124),
            Font=new Font("Segoe UI",9F,FontStyle.Bold), ForeColor=Color.FromArgb(44,59,77)
        };
        Label stepThreeHint = new Label {
            Text="Solte para concluir", AutoSize=false, Size=new Size(180,20), Location=new Point(48,146),
            Font=new Font("Segoe UI",8F), ForeColor=Color.FromArgb(117,133,152)
        };
        flowContent.Controls.Add(stepOneNumber); flowContent.Controls.Add(stepOneText); flowContent.Controls.Add(stepOneHint);
        flowContent.Controls.Add(stepTwoNumber); flowContent.Controls.Add(stepTwoText); flowContent.Controls.Add(stepTwoHint);
        flowContent.Controls.Add(stepThreeNumber); flowContent.Controls.Add(stepThreeText); flowContent.Controls.Add(stepThreeHint);

        galleryPanel = new Panel {
            BackColor=Color.FromArgb(12,20,34), Padding=new Padding(0)
        };
        galleryPanel.Paint += delegate(object sender, PaintEventArgs e) {
            Rectangle r=galleryPanel.ClientRectangle;
            r.Width-=1; r.Height-=1;
            using (Pen edge=new Pen(Color.FromArgb(39,58,82),1F))
            using (GraphicsPath shape=RoundedRectangle(r,10))
                e.Graphics.DrawPath(edge,shape);
        };
        Label galleryHeading = new Label {
            Text="CAPTURAS RECENTES", AutoSize=false, Size=new Size(220,18),
            Location=new Point(8,8), Font=new Font("Segoe UI",8F,FontStyle.Bold),
            ForeColor=Color.FromArgb(129,151,176)
        };
        galleryCount = new Label {
            Text="Carregando imagens...", AutoSize=false, Size=new Size(220,17),
            Location=new Point(8,28), Font=new Font("Segoe UI",7.5F),
            ForeColor=Color.FromArgb(151,169,190)
        };
        selectAllCaptures = new CheckBox {
            Text="Selecionar todas as exibidas", AutoSize=false, Size=new Size(220,24),
            Location=new Point(6,48), Checked=false, ForeColor=Color.FromArgb(211,224,240),
            BackColor=Color.FromArgb(18,30,47), Font=new Font("Segoe UI",8F,FontStyle.Bold),
            Cursor=Cursors.Hand, FlatStyle=FlatStyle.Flat,
            CheckAlign=ContentAlignment.MiddleLeft, TextAlign=ContentAlignment.MiddleLeft,
            UseVisualStyleBackColor=false
        };
        selectAllCaptures.CheckedChanged += delegate {
            if (updatingGallery) return;
            updatingGallery = true;
            foreach (CheckBox item in recentChecks) item.Checked = selectAllCaptures.Checked;
            updatingGallery = false;
            UpdateRecentSelection();
        };
        deleteSelectedCaptures = new NuvClipButton("EXCLUIR SELECIONADAS", false, true) {
            Location=new Point(6,76), Size=new Size(220,30), Enabled=false,
            Font=new Font("Segoe UI",7.5F,FontStyle.Bold), Anchor=AnchorStyles.Top|AnchorStyles.Left|AnchorStyles.Right
        };
        deleteSelectedCaptures.Click += delegate { DeleteSelectedCaptures(); };
        recentGallery = new FlowLayoutPanel {
            Location=new Point(6,114), Size=new Size(220,100),
            FlowDirection=FlowDirection.LeftToRight, WrapContents=true,
            AutoScroll=true, BackColor=Color.FromArgb(12,20,34),
            BorderStyle=BorderStyle.None, Padding=new Padding(0), Margin=new Padding(0),
            TabStop=true, RightToLeft=RightToLeft.No
        };
        recentGallery.HandleCreated += delegate {
            try { SetWindowTheme(recentGallery.Handle,"DarkMode_Explorer",null); } catch { }
        };
        recentGallery.MouseWheel += ScrollRecentGallery;
        recentGallery.VerticalScroll.SmallChange = 42;
        recentGallery.VerticalScroll.LargeChange = 126;
        galleryPanel.Controls.Add(galleryHeading);
        galleryPanel.Controls.Add(galleryCount);
        galleryPanel.Controls.Add(selectAllCaptures);
        galleryPanel.Controls.Add(deleteSelectedCaptures);
        galleryPanel.Controls.Add(recentGallery);

        shortcutHeading = new Label {
            Text="ATALHO", AutoSize=false, Size=new Size(166,18),
            Location=new Point(22,0), Anchor=AnchorStyles.Left|AnchorStyles.Bottom,
            Font=new Font("Segoe UI",8F,FontStyle.Bold), ForeColor=Color.FromArgb(125,143,163)
        };
        shortcutKey = new Label {
            Text="PRINT SCREEN", AutoSize=false, Size=new Size(166,32),
            Location=new Point(22,0), Anchor=AnchorStyles.Left|AnchorStyles.Bottom,
            TextAlign=ContentAlignment.MiddleCenter, Font=new Font("Segoe UI",8.5F,FontStyle.Bold),
            ForeColor=Color.FromArgb(163,200,228), BackColor=Color.FromArgb(27,43,65)
        };
        sideFooter = new Label {
            Text="NUVCLIP DESKTOP", AutoSize=false, Size=new Size(166,18),
            Location=new Point(22,0), Anchor=AnchorStyles.Left|AnchorStyles.Bottom,
            Font=new Font("Segoe UI",7.5F,FontStyle.Bold),
            ForeColor=Color.FromArgb(153,166,181)
        };
        sidebar.Controls.Add(toolsHeading);
        sidebar.Controls.Add(selectedTool);
        sidebar.Controls.Add(workflowHeading);
        sidebar.Controls.Add(flowContent);
        sidebar.Controls.Add(galleryPanel);
        sidebar.Controls.Add(shortcutHeading);
        sidebar.Controls.Add(shortcutKey);
        sidebar.Controls.Add(sideFooter);
        sidebar.Resize += delegate { LayoutSidebarSections(); };
        StyleSidebarCheckBox(selectAllCaptures);
        LayoutSidebarSections();

        // Right-hand settings panel.
        Panel settingsPanel = new Panel {
            Dock=DockStyle.Right, Width=270, BackColor=Color.White
        };
        settingsPanel.Paint += delegate(object sender, PaintEventArgs e) {
            using (Pen border = new Pen(Color.FromArgb(42,57,76),1F))
                e.Graphics.DrawLine(border,0,0,0,settingsPanel.Height);
        };
        Label settingsHeading = new Label {
            Text="CONFIGURAÇÕES", AutoSize=false, Size=new Size(220,22),
            Location=new Point(22,27), Font=new Font("Segoe UI",8F,FontStyle.Bold),
            ForeColor=Color.FromArgb(117,134,154)
        };
        Label savingHeading = new Label {
            Text="SALVAMENTO", AutoSize=false, Size=new Size(220,20),
            Location=new Point(22,70), Font=new Font("Segoe UI",8F,FontStyle.Bold),
            ForeColor=Color.FromArgb(49,68,91)
        };
        autoSaveCheckBox = new CheckBox {
            Text="Salvar automaticamente", AutoSize=false, Size=new Size(225,34),
            Location=new Point(22,103), Checked=true,
            ForeColor=Color.FromArgb(40,57,76), BackColor=Color.White,
            Font=new Font("Segoe UI",9F,FontStyle.Bold),
            Cursor=Cursors.Hand, FlatStyle=FlatStyle.Standard,
            CheckAlign=ContentAlignment.MiddleLeft, TextAlign=ContentAlignment.MiddleLeft
        };
        autoSaveCheckBox.CheckedChanged += ToggleAutoSave;
        Label autoSaveHint = new Label {
            Text="O recorte é gravado assim que você solta a seleção.",
            AutoSize=false, Size=new Size(218,42), Location=new Point(25,139),
            Font=new Font("Segoe UI",8F), ForeColor=Color.FromArgb(112,128,147)
        };
        Panel settingsDividerOne = new Panel {
            Location=new Point(22,196), Size=new Size(222,1), BackColor=Color.FromArgb(230,235,241)
        };
        Label destinationHeading = new Label {
            Text="PASTA DE DESTINO", AutoSize=false, Size=new Size(220,18),
            Location=new Point(22,218), Font=new Font("Segoe UI",8F,FontStyle.Bold),
            ForeColor=Color.FromArgb(117,134,154)
        };
        Label destinationValue = new Label {
            Text="NuvClip\\Prints", AutoSize=false, Size=new Size(220,24),
            Location=new Point(22,244), Font=new Font("Segoe UI",9F,FontStyle.Bold),
            ForeColor=Color.FromArgb(42,92,137)
        };
        Label destinationHint = new Label {
            Text="As imagens ficam na pasta do aplicativo.",
            AutoSize=false, Size=new Size(220,34), Location=new Point(22,269),
            Font=new Font("Segoe UI",8F), ForeColor=Color.FromArgb(112,128,147)
        };
        Panel settingsDividerTwo = new Panel {
            Location=new Point(22,318), Size=new Size(222,1), BackColor=Color.FromArgb(230,235,241)
        };
        Label formatHeading = new Label {
            Text="FORMATO", AutoSize=false, Size=new Size(220,18),
            Location=new Point(22,340), Font=new Font("Segoe UI",8F,FontStyle.Bold),
            ForeColor=Color.FromArgb(117,134,154)
        };
        Label formatValue = new Label {
            Text="PNG  ·  resolução original", AutoSize=false, Size=new Size(220,22),
            Location=new Point(22,365), Font=new Font("Segoe UI",8.5F),
            ForeColor=Color.FromArgb(47,65,86)
        };
        Label nameHeading = new Label {
            Text="NOME DOS ARQUIVOS", AutoSize=false, Size=new Size(220,18),
            Location=new Point(22,410), Font=new Font("Segoe UI",8F,FontStyle.Bold),
            ForeColor=Color.FromArgb(117,134,154)
        };
        Label nameValue = new Label {
            Text="Gerado automaticamente", AutoSize=false, Size=new Size(220,22),
            Location=new Point(22,435), Font=new Font("Segoe UI",8.5F),
            ForeColor=Color.FromArgb(47,65,86)
        };
        settingsPanel.Controls.Add(settingsHeading);
        settingsPanel.Controls.Add(savingHeading);
        settingsPanel.Controls.Add(autoSaveCheckBox);
        settingsPanel.Controls.Add(autoSaveHint);
        settingsPanel.Controls.Add(settingsDividerOne);
        settingsPanel.Controls.Add(destinationHeading);
        settingsPanel.Controls.Add(destinationValue);
        settingsPanel.Controls.Add(destinationHint);
        settingsPanel.Controls.Add(settingsDividerTwo);
        settingsPanel.Controls.Add(formatHeading);
        settingsPanel.Controls.Add(formatValue);
        settingsPanel.Controls.Add(nameHeading);
        settingsPanel.Controls.Add(nameValue);

        // Main working canvas and preview.
        Panel workspace = new Panel {
            Dock=DockStyle.Fill, BackColor=Color.FromArgb(235,240,246)
        };
        Panel workspaceHeading = new Panel {
            Dock=DockStyle.Top, Height=76, BackColor=Color.FromArgb(235,240,246)
        };
        Label workspaceTitle = new Label {
            Text="Área de trabalho", AutoSize=false, Size=new Size(350,27),
            Location=new Point(26,13), Font=new Font("Segoe UI",15F,FontStyle.Bold),
            ForeColor=Color.FromArgb(39,54,73), BackColor=Color.Transparent
        };
        Label workspaceSub = new Label {
            Text="Selecione a região da tela que deseja manter.",
            AutoSize=false, Size=new Size(420,22), Location=new Point(28,42),
            Font=new Font("Segoe UI",8.5F), ForeColor=Color.FromArgb(113,129,148),
            BackColor=Color.Transparent
        };
        workspaceHeading.Controls.Add(workspaceTitle);
        workspaceHeading.Controls.Add(workspaceSub);

        footer = new Panel {
            Dock=DockStyle.Bottom, Height=110, BackColor=Color.White
        };
        footer.Paint += delegate(object sender, PaintEventArgs e) {
            using (Pen border = new Pen(Color.FromArgb(218,226,235),1F))
                e.Graphics.DrawLine(border,0,0,footer.Width,0);
        };
        status = new Label {
            Text="Pronto para capturar.", AutoSize=false, Size=new Size(290,28),
            Location=new Point(22,27), Font=new Font("Segoe UI",8.5F,FontStyle.Bold),
            ForeColor=Color.FromArgb(90,108,130), BackColor=Color.Transparent
        };
        saveButton = new NuvClipButton("SALVAR RECORTE", true) {
            Size=new Size(154,44), Anchor=AnchorStyles.Top|AnchorStyles.Right
        };
        deleteButton = new NuvClipButton("EXCLUIR", false, true) {
            Size=new Size(100,44), Anchor=AnchorStyles.Top|AnchorStyles.Right
        };
        closeButton = new NuvClipButton("FECHAR", false) {
            Size=new Size(100,44), Anchor=AnchorStyles.Top|AnchorStyles.Right
        };
        saveButton.Enabled=false;
        saveButton.Click += Save;
        deleteButton.Click += delegate { ClearCapture(); Hide(); };
        closeButton.Click += delegate {
            status.Text="NuvClip continua ativo na bandeja do Windows.";
            Hide();
        };
        footer.Resize += delegate {
            status.Width=Math.Max(120,footer.Width-450);
            saveButton.Location=new Point(footer.Width-394,19);
            deleteButton.Location=new Point(footer.Width-226,19);
            closeButton.Location=new Point(footer.Width-112,19);
        };
        status.Width=Math.Max(120,footer.Width-450);
        saveButton.Location=new Point(footer.Width-394,19);
        deleteButton.Location=new Point(footer.Width-226,19);
        closeButton.Location=new Point(footer.Width-112,19);
        footer.Controls.Add(status);
        footer.Controls.Add(saveButton);
        footer.Controls.Add(deleteButton);
        footer.Controls.Add(closeButton);
        Label copyrightLabel = new Label {
            Text="© 2026 Andresa Emanuelle Menezes Silva Gaudêncio · Todos os direitos reservados.",
            AutoSize=false, Size=new Size(340,18), Location=new Point(22,86),
            Font=new Font("Segoe UI",7F,FontStyle.Bold),
            ForeColor=Color.FromArgb(129,151,176), BackColor=Color.Transparent
        };
        footer.Controls.Add(copyrightLabel);
        LinkLabel githubLink = new LinkLabel {
            Text="GitHub: eiisrael/NuvClip", AutoSize=false, Size=new Size(150,18),
            Location=new Point(365,86), Font=new Font("Segoe UI",7F,FontStyle.Bold),
            LinkColor=Color.FromArgb(67,171,232), ActiveLinkColor=Color.FromArgb(111,205,255),
            VisitedLinkColor=Color.FromArgb(67,171,232), BackColor=Color.Transparent
        };
        githubLink.LinkClicked += delegate {
            try { Process.Start(new ProcessStartInfo("https://github.com/eiisrael/NuvClip") { UseShellExecute=true }); }
            catch { status.Text="Não foi possível abrir o GitHub."; }
        };
        footer.Controls.Add(githubLink);

        Panel previewFrame = new Panel {
            Dock=DockStyle.Fill, BackColor=Color.FromArgb(226,232,240),
            Padding=new Padding(22,14,22,18)
        };
        previewFrame.Paint += delegate(object sender, PaintEventArgs e) {
            Rectangle r=previewFrame.ClientRectangle;
            r.Width-=1; r.Height-=1;
            using (Pen border=new Pen(Color.FromArgb(208,217,228),1F))
                e.Graphics.DrawRectangle(border,r);
        };
        Panel imageSurface = new Panel {
            Dock=DockStyle.Fill, BackColor=Color.White,
            Padding=new Padding(1)
        };
        preview = new CropPictureBox {
            Dock=DockStyle.Fill, BackColor=Color.FromArgb(240,243,247)
        };
        emptyState = new Label {
            Dock=DockStyle.Fill, Text="Aguardando captura. Pressione PRINT SCREEN para começar.",
            TextAlign=ContentAlignment.MiddleCenter, BackColor=Color.FromArgb(240,243,247),
            ForeColor=Color.FromArgb(123,139,158), Font=new Font("Segoe UI",10F),
            Visible=true
        };
        preview.SelectionChanged += delegate(bool selected) {
            saveButton.Enabled=selected;
            if (selected && autoSaveEnabled) {
                status.Text="Salvando recorte...";
                SaveAutomatically();
            } else {
                status.Text=selected ? "Área selecionada. Salve quando estiver pronto." :
                    (autoSaveEnabled ? "Pronto para capturar." : "Salvamento automático desativado.");
            }
        };
        imageSurface.Controls.Add(preview);
        imageSurface.Controls.Add(emptyState);
        previewFrame.Controls.Add(imageSurface);
        workspace.Controls.Add(previewFrame);
        workspace.Controls.Add(footer);
        workspace.Controls.Add(workspaceHeading);

        Controls.Add(workspace);
        Controls.Add(settingsPanel);
        Controls.Add(sidebar);
        Controls.Add(header);
        ApplyDarkTheme();
        RefreshRecentCaptures();
    }

    private void ToggleFlow() {
        flowExpanded = !flowExpanded;
        LayoutSidebarSections();
    }

    private void LayoutSidebarSections() {
        if (sidebar == null || workflowHeading == null || flowContent == null ||
            galleryPanel == null || recentGallery == null) return;

        workflowHeading.Text = flowExpanded ? "FLUXO DE CAPTURA   ▾" : "FLUXO DE CAPTURA   ▸";
        flowContent.Visible = flowExpanded;

        int galleryTop = flowExpanded ? 374 : 180;
        int bottomReserved = 116;
        galleryPanel.Location = new Point(12,galleryTop);
        galleryPanel.Size = new Size(Math.Max(220,sidebar.ClientSize.Width-24),
            Math.Max(116,sidebar.ClientSize.Height-galleryTop-bottomReserved));

        int innerWidth = Math.Max(184,galleryPanel.ClientSize.Width-16);
        recentGallery.Location = new Point(8,114);
        recentGallery.Size = new Size(innerWidth,
            Math.Max(30,galleryPanel.ClientSize.Height-122));
        if (galleryCount != null) galleryCount.Width = innerWidth;
        if (selectAllCaptures != null) selectAllCaptures.Width = innerWidth;
        if (deleteSelectedCaptures != null) deleteSelectedCaptures.Width = innerWidth;
        recentGallery.PerformLayout();
        galleryPanel.Invalidate();

        shortcutHeading.Location = new Point(22,sidebar.ClientSize.Height-112);
        shortcutKey.Location = new Point(22,sidebar.ClientSize.Height-88);
        sideFooter.Location = new Point(22,sidebar.ClientSize.Height-34);
        sidebar.Invalidate();
    }

    private void RefreshRecentCaptures() {
        if (recentGallery == null || recentGallery.IsDisposed) return;

        updatingGallery = true;
        recentGallery.SuspendLayout();
        recentGallery.AutoScrollPosition = Point.Empty;

        foreach (Control card in recentGallery.Controls) {
            foreach (Control child in card.Controls) {
                PictureBox picture = child as PictureBox;
                if (picture != null && picture.Image != null) {
                    Image oldImage = picture.Image;
                    picture.Image = null;
                    oldImage.Dispose();
                }
            }
            card.Dispose();
        }
        recentGallery.Controls.Clear();
        recentChecks.Clear();

        try {
            string folder = GetPrintsFolder();
            string[] files = Directory.GetFiles(folder,"*.png");
            Array.Sort(files, delegate(string a, string b) {
                return File.GetLastWriteTimeUtc(b).CompareTo(File.GetLastWriteTimeUtc(a));
            });

            int visibleCount = Math.Min(files.Length,40);
            galleryTotalFiles = files.Length;
            galleryVisibleCount = visibleCount;
            galleryCount.Text = files.Length+" imagens  ·  últimas "+visibleCount+" exibidas";

            for (int i=0; i<visibleCount; i++) {
                string filePath = files[i];
                Panel card = new Panel {
                    Size=new Size(98,112), Margin=new Padding(2),
                    BackColor=Color.FromArgb(20,32,49), Padding=new Padding(0)
                };
                card.Paint += delegate(object sender, PaintEventArgs e) {
                    Rectangle bounds = card.ClientRectangle;
                    bounds.Width-=1; bounds.Height-=1;
                    using (Pen border = new Pen(Color.FromArgb(47,67,92),1F))
                    using (GraphicsPath shape = RoundedRectangle(bounds,7))
                        e.Graphics.DrawPath(border,shape);
                };

                PictureBox thumb = new PictureBox {
                    Location=new Point(4,4), Size=new Size(90,54),
                    SizeMode=PictureBoxSizeMode.Zoom,
                    BackColor=Color.FromArgb(9,16,28)
                };
                try {
                    using (Image source = Image.FromFile(filePath))
                        thumb.Image = new Bitmap(source,new Size(180,108));
                } catch { }

                Label fileLabel = new Label {
                    Location=new Point(4,60), Size=new Size(90,16),
                    Text=Path.GetFileNameWithoutExtension(filePath),
                    AutoEllipsis=true, Font=new Font("Segoe UI",6.5F,FontStyle.Regular),
                    ForeColor=Color.FromArgb(158,181,207),
                    TextAlign=ContentAlignment.MiddleCenter,
                    BackColor=Color.Transparent
                };

                CheckBox mark = new CheckBox {
                    Location=new Point(4,80), Size=new Size(90,22),
                    Text="Excluir", AutoSize=false, Checked=false,
                    Font=new Font("Segoe UI",7.5F,FontStyle.Bold),
                    Tag=filePath
                };
                mark.CheckedChanged += delegate {
                    if (!updatingGallery) UpdateRecentSelection();
                };

                recentChecks.Add(mark);
                card.Controls.Add(thumb);
                card.Controls.Add(fileLabel);
                card.Controls.Add(mark);
                StyleSidebarCheckBox(mark);
                recentGallery.Controls.Add(card);
                WireGalleryWheel(card);
            }

            if (visibleCount == 0) {
                Label empty = new Label {
                    AutoSize=false, Size=new Size(Math.Max(170,recentGallery.ClientSize.Width-8),58),
                    Text="Nenhuma captura salva ainda.\nUse PRINT SCREEN para começar.",
                    TextAlign=ContentAlignment.MiddleCenter,
                    ForeColor=Color.FromArgb(132,151,174),
                    Font=new Font("Segoe UI",8F)
                };
                recentGallery.Controls.Add(empty);
                WireGalleryWheel(empty);
            }
        } catch (Exception ex) {
            galleryCount.Text = "Falha ao carregar a galeria.";
            Label error = new Label {
                AutoSize=false, Size=new Size(Math.Max(170,recentGallery.ClientSize.Width-8),54),
                Text=ex.Message, ForeColor=Color.FromArgb(217,145,155),
                Font=new Font("Segoe UI",7F)
            };
            recentGallery.Controls.Add(error);
        }

        recentGallery.ResumeLayout(true);
        updatingGallery = false;

        if (selectAllCaptures != null) {
            selectAllCaptures.Checked = false;
            selectAllCaptures.Enabled = recentChecks.Count > 0;
            selectAllCaptures.Text = "Selecionar todas as exibidas";
        }
        UpdateRecentSelection();
    }

    private void UpdateRecentSelection() {
        if (galleryCount == null || deleteSelectedCaptures == null) return;
        int selected = 0;
        foreach (CheckBox item in recentChecks) if (item.Checked) selected++;
        deleteSelectedCaptures.Enabled = selected > 0;
        deleteSelectedCaptures.Text = selected > 0 ? "EXCLUIR ("+selected+")" : "EXCLUIR SELECIONADAS";
        galleryCount.Text = galleryTotalFiles+" imagens  ·  "+
            (selected > 0 ? selected+" selecionadas" : "últimas "+galleryVisibleCount+" exibidas");
        if (!updatingGallery && recentChecks.Count > 0) {
            bool all = selected == recentChecks.Count;
            if (selectAllCaptures.Checked != all) {
                updatingGallery = true;
                selectAllCaptures.Checked = all;
                updatingGallery = false;
            }
        }
    }

    private void DeleteSelectedCaptures() {
        List<string> paths = new List<string>();
        foreach (CheckBox item in recentChecks) {
            if (item.Checked && item.Tag is string) paths.Add((string)item.Tag);
        }
        if (paths.Count == 0) return;
        DialogResult answer = MessageBox.Show(
            "Excluir "+paths.Count+" captura(s) selecionada(s) da pasta Prints? Esta ação não pode ser desfeita.",
            "NuvClip - Excluir capturas",MessageBoxButtons.YesNo,MessageBoxIcon.Warning);
        if (answer != DialogResult.Yes) return;

        int deleted = 0;
        int failed = 0;
        foreach (string path in paths) {
            try {
                if (File.Exists(path)) { File.Delete(path); deleted++; }
            } catch { failed++; }
        }
        RefreshRecentCaptures();
        status.Text = deleted+" captura(s) excluída(s)."+(failed > 0 ? " Falha ao excluir "+failed+" arquivo(s)." : "");
    }

    private void ApplyDarkTheme() {
        BackColor = Color.FromArgb(10,16,28);
        ForeColor = Color.FromArgb(221,231,243);
        ApplyDarkThemeTo(this);
        if (emptyState != null) {
            emptyState.BackColor = Color.FromArgb(13,21,35);
            emptyState.ForeColor = Color.FromArgb(137,155,179);
        }
        StyleSidebarCheckBox(autoSaveCheckBox);
        StyleSidebarCheckBox(selectAllCaptures);
    }

    private void ApplyDarkThemeTo(Control root) {
        foreach (Control item in root.Controls) {
            if (item is Panel) {
                Panel p = (Panel)item;
                if (Object.ReferenceEquals(p, header)) p.BackColor = Color.FromArgb(19,31,49);
                else if (p.Dock == DockStyle.Left) p.BackColor = Color.FromArgb(15,25,41);
                else if (p.Dock == DockStyle.Right) p.BackColor = Color.FromArgb(17,28,45);
                else if (p.Dock == DockStyle.Bottom) p.BackColor = Color.FromArgb(18,29,46);
                else if (p.Dock == DockStyle.Top) p.BackColor = Color.FromArgb(13,22,37);
                else if (p.Height <= 1) p.BackColor = Color.FromArgb(42,57,76);
                else if (p.Width == 8 && p.Height == 8) p.BackColor = Color.FromArgb(67,190,139);
                else if (p.Width == 3) p.BackColor = Color.FromArgb(49,177,226);
                else if (p.Width >= 240 && p.Height == 66) p.BackColor = Color.FromArgb(20,34,53);
                else if (Object.ReferenceEquals(p,flowContent)) p.BackColor = Color.FromArgb(16,27,44);
                else if (Object.ReferenceEquals(p,galleryPanel) || Object.ReferenceEquals(p,recentGallery)) p.BackColor = Color.FromArgb(12,20,34);
                else if (p.Padding.Left >= 20) p.BackColor = Color.FromArgb(9,16,28);
                else if (p.Padding.Left == 1) p.BackColor = Color.FromArgb(16,27,44);
                else p.BackColor = Color.FromArgb(12,20,34);
            } else if (item is CheckBox) {
                StyleSidebarCheckBox((CheckBox)item);
            } else if (item is Label) {
                Label label = (Label)item;
                string value = (label.Text ?? String.Empty).Trim();
                label.BackColor = Color.Transparent;
                label.ForeColor = Color.FromArgb(207,219,234);
                if (value == "NuvClip" || value == "Área de trabalho") label.ForeColor = Color.FromArgb(245,248,253);
                else if (value == "RECORTE" || value == "NuvClip\\\\Prints") label.ForeColor = Color.FromArgb(111,200,239);
                else if (value.StartsWith("0") && value.Length <= 3) label.ForeColor = Color.FromArgb(69,178,229);
                else if (value == "FERRAMENTAS" || value == "FLUXO DE CAPTURA" || value == "ATALHO" || value == "CONFIGURAÇÕES" || value == "SALVAMENTO" || value == "PASTA DE DESTINO" || value == "FORMATO" || value == "NOME DOS ARQUIVOS" || value == "NUVCLIP DESKTOP") label.ForeColor = Color.FromArgb(129,151,176);
                else if (value == "Seleção retangular" || value.Contains("Pressione") || value.Contains("Arraste") || value.Contains("Solte") || value.Contains("imagens ficam") || value.Contains("gravado assim") || value == "CAPTURA DE TELA") label.ForeColor = Color.FromArgb(151,169,190);
                else if (value == "PRINT SCREEN" || value == "PNG  ·  resolução original" || value == "Gerado automaticamente") {
                    label.ForeColor = Color.FromArgb(163,200,228);
                    if (value == "PRINT SCREEN") label.BackColor = Color.FromArgb(27,43,65);
                }
            }
            ApplyDarkThemeTo(item);
        }
    }

    public void HideForCapture() { if (Visible) Hide(); }

    public void ShowCapture(Bitmap bitmap) {
        RefreshRecentCaptures();
        Image old=preview.Image; preview.Image=bitmap; if (old!=null) old.Dispose();
        if (emptyState != null) emptyState.Visible=false;
        preview.ClearSelection(); saveButton.Enabled=false; status.Text=autoSaveEnabled ? "Pronto. Selecione a área que deseja recortar." : "Selecione a área que deseja recortar.";
        WindowState=FormWindowState.Normal; Show(); BringToFront(); Activate();
    }

    public void ShowExisting() {
        RefreshRecentCaptures();
        WindowState=FormWindowState.Normal;
        Show();
        BringToFront();
        Activate();
    }

    private void ClearCapture() {
        Image old=preview.Image; preview.Image=null; if (old!=null) old.Dispose();
        if (emptyState != null) emptyState.Visible=true;
        preview.ClearSelection(); saveButton.Enabled=false;
        status.Text=autoSaveEnabled ? "Auto salvar ligado. Pressione PRINT SCREEN para tirar outra." : "Captura excluída. Pressione PRINT SCREEN para tirar outra.";
    }

    private string GetPrintsFolder() {
        string home=Environment.GetEnvironmentVariable("NUVCLIP_HOME");
        if (String.IsNullOrEmpty(home)) home=AppDomain.CurrentDomain.BaseDirectory;
        string folder=Path.Combine(home,"Prints");
        Directory.CreateDirectory(folder);
        return folder;
    }

    private void SaveCropToPath(string filePath, Rectangle crop) {
        using (Bitmap cropped=new Bitmap(crop.Width,crop.Height,PixelFormat.Format32bppArgb))
        using (Graphics g=Graphics.FromImage(cropped)) {
            g.DrawImage(preview.Image,new Rectangle(0,0,crop.Width,crop.Height),crop,GraphicsUnit.Pixel);
            cropped.Save(filePath,ImageFormat.Png);
        }
    }

    private void ToggleAutoSave(object sender, EventArgs e) {
        autoSaveEnabled=autoSaveCheckBox.Checked;
        if (autoSaveEnabled && preview.Image!=null && preview.HasSelection) {
            status.Text="Salvando a área já selecionada...";
            SaveAutomatically();
        } else {
            status.Text=autoSaveEnabled ? "Auto salvar ligado. Selecione uma área." : "Auto salvar desligado. Use Salvar recorte quando desejar.";
        }
    }

    private void SaveAutomatically() {
        if (preview.Image==null || !preview.HasSelection) return;
        Rectangle crop=preview.SourceRectangle();
        if (crop.Width<2 || crop.Height<2) return;
        try {
            string folder=GetPrintsFolder();
            string fileName="Recorte_"+Guid.NewGuid().ToString("N").Substring(0,12)+".png";
            string filePath=Path.Combine(folder,fileName);
            while (File.Exists(filePath)) {
                fileName="Recorte_"+Guid.NewGuid().ToString("N").Substring(0,12)+".png";
                filePath=Path.Combine(folder,fileName);
            }
            SaveCropToPath(filePath,crop);
            RefreshRecentCaptures();
            status.Text="Recorte salvo: "+fileName;
            if (onSaved != null) onSaved(fileName);
        } catch (Exception ex) {
            status.Text="Falha ao salvar automaticamente.";
            MessageBox.Show("Não foi possível salvar o recorte automaticamente.\n\n"+ex.Message,"NuvClip",MessageBoxButtons.OK,MessageBoxIcon.Error);
        }
    }

    private void Save(object sender, EventArgs e) {
        if (preview.Image==null || !preview.HasSelection) return;
        Rectangle crop=preview.SourceRectangle();
        if (crop.Width<2 || crop.Height<2) return;
        string folder=GetPrintsFolder();
        using (SaveFileDialog dialog=new SaveFileDialog()) {
            dialog.Title="Salvar recorte"; dialog.Filter="Imagem PNG (*.png)|*.png";
            dialog.DefaultExt="png"; dialog.AddExtension=true; dialog.InitialDirectory=folder;
            dialog.FileName="Captura_"+DateTime.Now.ToString("yyyyMMdd_HHmmss")+".png";
            if (dialog.ShowDialog(this)!=DialogResult.OK) return;
            try {
                SaveCropToPath(dialog.FileName,crop);
                RefreshRecentCaptures();
                status.Text="Salvo: "+Path.GetFileName(dialog.FileName);
            } catch (Exception ex) {
                MessageBox.Show("Não foi possível salvar o recorte.\n\n"+ex.Message,"NuvClip",MessageBoxButtons.OK,MessageBoxIcon.Error);
            }
        }
    }
}

internal sealed class NuvClipButton : Button {
    private readonly bool primary;
    private readonly bool danger;
    private bool hovering;
    private bool pressed;

    public NuvClipButton(string caption, bool isPrimary, bool isDanger = false) {
        primary = isPrimary;
        danger = isDanger;
        Text = caption;
        Font = new Font("Segoe UI",9F,FontStyle.Bold);
        ForeColor = Color.White;
        FlatStyle = FlatStyle.Flat;
        FlatAppearance.BorderSize = 0;
        BackColor = Color.Transparent;
        UseVisualStyleBackColor = false;
        Cursor = Cursors.Hand;
        TabStop = false;
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
            ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        MouseEnter += delegate { hovering=true; Invalidate(); };
        MouseLeave += delegate { hovering=false; pressed=false; Invalidate(); };
    }

    private GraphicsPath Rounded(Rectangle r, int radius) {
        GraphicsPath path = new GraphicsPath();
        int d = radius * 2;
        path.AddArc(r.Left,r.Top,d,d,180,90);
        path.AddArc(r.Right-d,r.Top,d,d,270,90);
        path.AddArc(r.Right-d,r.Bottom-d,d,d,0,90);
        path.AddArc(r.Left,r.Bottom-d,d,d,90,90);
        path.CloseFigure();
        return path;
    }

    protected override void OnPaintBackground(PaintEventArgs e) { }

    protected override void OnMouseDown(MouseEventArgs e) {
        base.OnMouseDown(e);
        if (e.Button==MouseButtons.Left) { pressed=true; Invalidate(); }
    }

    protected override void OnMouseUp(MouseEventArgs e) {
        base.OnMouseUp(e);
        pressed=false; Invalidate();
    }

    protected override void OnPaint(PaintEventArgs e) {
        Graphics g=e.Graphics;
        // Pinta toda a superfície do controle com a mesma cor do rodapé.
        // Isso elimina o retângulo preto que aparecia atrás do gradiente arredondado.
        g.Clear(Parent != null ? Parent.BackColor : Color.FromArgb(18,29,46));
        g.SmoothingMode=SmoothingMode.AntiAlias;
        g.PixelOffsetMode=PixelOffsetMode.HighQuality;
        Rectangle r=ClientRectangle;
        r.Width=Math.Max(1,r.Width-1); r.Height=Math.Max(1,r.Height-1);

        Color top, bottom, edge;
        if (primary) {
            top=hovering ? Color.FromArgb(42,198,245) : Color.FromArgb(0,157,219);
            bottom=hovering ? Color.FromArgb(100,91,239) : Color.FromArgb(57,82,205);
            edge=hovering ? Color.FromArgb(128,211,255) : Color.FromArgb(55,157,221);
        } else if (danger) {
            top=hovering ? Color.FromArgb(151,57,76) : Color.FromArgb(111,42,61);
            bottom=hovering ? Color.FromArgb(91,35,58) : Color.FromArgb(69,29,48);
            edge=hovering ? Color.FromArgb(191,91,112) : Color.FromArgb(129,54,74);
        } else {
            top=hovering ? Color.FromArgb(54,75,101) : Color.FromArgb(37,55,78);
            bottom=hovering ? Color.FromArgb(35,49,72) : Color.FromArgb(25,38,58);
            edge=hovering ? Color.FromArgb(102,131,163) : Color.FromArgb(65,87,114);
        }
        if (pressed) {
            top=Color.FromArgb(Math.Max(0,top.R-18),Math.Max(0,top.G-18),Math.Max(0,top.B-18));
            bottom=Color.FromArgb(Math.Max(0,bottom.R-14),Math.Max(0,bottom.G-14),Math.Max(0,bottom.B-14));
        }

        using (GraphicsPath shadowShape=Rounded(new Rectangle(r.X,r.Y+2,r.Width,r.Height),10))
        using (SolidBrush shadow=new SolidBrush(Color.FromArgb(85,0,0,0)))
            g.FillPath(shadow,shadowShape);
        using (GraphicsPath shape=Rounded(r,10))
        using (LinearGradientBrush fill=new LinearGradientBrush(r,top,bottom,18F))
        using (Pen outline=new Pen(edge,1F)) {
            g.FillPath(fill,shape);
            g.DrawPath(outline,shape);
            if (primary) {
                using (Pen highlight=new Pen(Color.FromArgb(58,255,255,255),1F))
                    g.DrawLine(highlight,r.Left+12,r.Top+1,r.Right-12,r.Top+1);
            }
        }
        Color textColor=!Enabled ? Color.FromArgb(124,140,159) : Color.FromArgb(248,251,255);
        TextRenderer.DrawText(g,Text,Font,r,textColor,
            TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|
            TextFormatFlags.EndEllipsis|TextFormatFlags.SingleLine);
    }
}

internal sealed class CropPictureBox : PictureBox {
    private Point start, current;
    private bool dragging;
    private Rectangle selection;
    public event Action<bool> SelectionChanged;
    public bool HasSelection { get { return selection.Width>=6 && selection.Height>=6; } }

    public CropPictureBox() { DoubleBuffered=true; SizeMode=PictureBoxSizeMode.Zoom; Cursor=Cursors.Cross; }
    public void ClearSelection() { dragging=false; selection=Rectangle.Empty; Invalidate(); if (SelectionChanged!=null) SelectionChanged(false); }

    private Rectangle DisplayRect() {
        if (Image==null || ClientSize.Width<1 || ClientSize.Height<1) return Rectangle.Empty;
        float scale=Math.Min((float)ClientSize.Width/Image.Width,(float)ClientSize.Height/Image.Height);
        int w=Math.Max(1,(int)Math.Round(Image.Width*scale)), h=Math.Max(1,(int)Math.Round(Image.Height*scale));
        return new Rectangle((ClientSize.Width-w)/2,(ClientSize.Height-h)/2,w,h);
    }

    protected override void OnMouseDown(MouseEventArgs e) {
        base.OnMouseDown(e);
        if (e.Button!=MouseButtons.Left || Image==null || !DisplayRect().Contains(e.Location)) return;
        start=e.Location; current=e.Location; dragging=true; selection=Rectangle.Empty; Capture=true; Invalidate();
    }
    protected override void OnMouseMove(MouseEventArgs e) { base.OnMouseMove(e); if (dragging) { current=e.Location; UpdateSelection(); } }
    protected override void OnMouseUp(MouseEventArgs e) {
        base.OnMouseUp(e); if (!dragging || e.Button!=MouseButtons.Left) return;
        current=e.Location; dragging=false; Capture=false; UpdateSelection();
        if (SelectionChanged!=null) SelectionChanged(HasSelection);
    }
    private void UpdateSelection() {
        Rectangle r=DisplayRect();
        int l=Math.Max(r.Left,Math.Min(start.X,current.X)), t=Math.Max(r.Top,Math.Min(start.Y,current.Y));
        int right=Math.Min(r.Right,Math.Max(start.X,current.X)), bottom=Math.Min(r.Bottom,Math.Max(start.Y,current.Y));
        selection=Rectangle.FromLTRB(l,t,Math.Max(l,right),Math.Max(t,bottom)); Invalidate();
    }
    protected override void OnPaint(PaintEventArgs e) {
        base.OnPaint(e); if (!HasSelection) return;
        e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
        using (Region outside=new Region(ClientRectangle))
        using (SolidBrush shade=new SolidBrush(Color.FromArgb(118,25,38,55)))
        using (Pen edge=new Pen(Color.FromArgb(39,126,190),2F))
        using (Pen inner=new Pen(Color.FromArgb(248,251,255),1F)) {
            outside.Exclude(selection);
            e.Graphics.FillRegion(shade,outside);
            e.Graphics.DrawRectangle(edge,selection.X,selection.Y,
                Math.Max(1,selection.Width-1),Math.Max(1,selection.Height-1));
            inner.DashStyle=DashStyle.Dash;
            e.Graphics.DrawRectangle(inner,selection.X+2,selection.Y+2,
                Math.Max(1,selection.Width-5),Math.Max(1,selection.Height-5));
        }
    }
    public Rectangle SourceRectangle() {
        if (Image==null || !HasSelection) return Rectangle.Empty;
        Rectangle shown=DisplayRect();
        double sx=(double)Image.Width/shown.Width, sy=(double)Image.Height/shown.Height;
        int x=(int)Math.Floor((selection.Left-shown.Left)*sx), y=(int)Math.Floor((selection.Top-shown.Top)*sy);
        int right=(int)Math.Ceiling((selection.Right-shown.Left)*sx), bottom=(int)Math.Ceiling((selection.Bottom-shown.Top)*sy);
        x=Math.Max(0,Math.Min(Image.Width-1,x)); y=Math.Max(0,Math.Min(Image.Height-1,y));
        right=Math.Max(x+1,Math.Min(Image.Width,right)); bottom=Math.Max(y+1,Math.Min(Image.Height,bottom));
        return Rectangle.FromLTRB(x,y,right,bottom);
    }
}
'@
    Add-Type -TypeDefinition $source -Language CSharp -ReferencedAssemblies @('System.Windows.Forms.dll','System.Drawing.dll') -ErrorAction Stop
    [NuvClipEntry]::Start()
}
catch {
    $logDir = Join-Path $env:LOCALAPPDATA 'NuvClip'
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null
    $_ | Out-String | Set-Content -Encoding UTF8 (Join-Path $logDir 'erro.log')
    try {
        $msg = "O NuvClip não conseguiu iniciar." + [Environment]::NewLine + [Environment]::NewLine + $_.Exception.Message
        [System.Windows.Forms.MessageBox]::Show($msg, "NuvClip") | Out-Null
    } catch {}
}