using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using System.Web.Script.Serialization;

namespace QuickSnip
{
    static class Program
    {
        [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);

        [STAThread]
        static int Main(string[] args)
        {
            if (Array.IndexOf(args, "--self-test") >= 0)
            {
                if (!Shortcut.Test() || !ShortcutWindow.Test()) return 12;
                if (HotKeys.Valid(Keys.A) || !HotKeys.Valid(Keys.F3) ||
                    !HotKeys.Valid(Keys.Control | Keys.Alt | Keys.P) || HotKeys.Valid(Keys.ShiftKey)) return 8;
                int result = Canvas.Test();
                return result == 0 ? Overlay.Test() : result;
            }
            // Screen coordinates and GDI capture must both be in physical pixels,
            // including secondary monitors with a different scale or negative X.
            try { SetProcessDpiAwarenessContext((IntPtr)(-4)); }
            catch (EntryPointNotFoundException) { }
            return ToolBridge.Run(args, () => new Settings());
        }
    }

    sealed class Pin : Form
    {
        readonly Bitmap image;
        Point anchor;
        bool dragging;
        double scale = 1;

        public Pin(Bitmap image, Point at)
        {
            this.image = image;
            FormBorderStyle = FormBorderStyle.None;
            AutoScaleMode = AutoScaleMode.None;
            StartPosition = FormStartPosition.Manual;
            TopMost = true;
            ShowInTaskbar = false;
            DoubleBuffered = true;
            Cursor = Cursors.SizeAll;
            Bounds = new Rectangle(at, image.Size);
            var menu = new ContextMenuStrip();
            menu.Items.Add("复制原图", null, delegate {
                try { Clipboard.SetImage(image); }
                catch (Exception e) { MessageBox.Show(this, e.Message); }
            });
            menu.Items.Add("原始大小", null, delegate { scale = 1; Size = image.Size; Invalidate(); });
            menu.Items.Add(new ToolStripSeparator());
            foreach (int percent in new[] { 100, 80, 60, 40, 20 })
                menu.Items.Add("不透明度 " + percent + "%", null, delegate { Opacity = percent / 100.0; });
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("关闭贴图", null, delegate { Close(); });
            Desk.Apply(menu);
            ContextMenuStrip = menu;
            MouseDown += (s, e) => { if (e.Button == MouseButtons.Left) { dragging = true; anchor = e.Location; } };
            MouseMove += (s, e) => { if (dragging) Location = new Point(Left + e.X - anchor.X, Top + e.Y - anchor.Y); };
            MouseUp += delegate { dragging = false; };
            MouseDoubleClick += (s, e) => { if (e.Button == MouseButtons.Left) Close(); };
            KeyDown += (s, e) => { if (e.KeyCode == Keys.Escape) Close(); };
            MouseWheel += Zoom;
            Disposed += delegate { image.Dispose(); menu.Dispose(); };
        }

        void Zoom(object sender, MouseEventArgs e)
        {
            double before = scale;
            scale = Math.Max(0.08, Math.Min(5, scale * Math.Pow(1.13, e.Delta / 120.0)));
            double ratio = scale / before;
            Bounds = new Rectangle(Left + (int)(e.X * (1 - ratio)), Top + (int)(e.Y * (1 - ratio)),
                Math.Max(1, (int)Math.Round(image.Width * scale)), Math.Max(1, (int)Math.Round(image.Height * scale)));
            Invalidate();
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            if (Size == image.Size) e.Graphics.DrawImageUnscaled(image, 0, 0);
            else e.Graphics.DrawImage(image, ClientRectangle);
        }
    }

    public sealed class HotKeys
    {
        public Keys Snip = Keys.F1, Pin = Keys.F3;
        public bool Magnify = true;
        public string SaveFolder {get;set;}

        public static bool Valid(Keys key)
        {
            var code = key & Keys.KeyCode;
            return (code >= Keys.F1 && code <= Keys.F24) ||
                ((key & (Keys.Control | Keys.Alt)) != 0 && ((code >= Keys.A && code <= Keys.Z) ||
                (code >= Keys.D0 && code <= Keys.D9) || code == Keys.Space || code == Keys.PrintScreen));
        }

        public static string Describe(Keys key) { return new KeysConverter().ConvertToString(key); }
    }

    sealed partial class Settings : Form
    {
        readonly string file = Path.Combine(ToolBridge.DataDir, "settings.json");
        readonly Label status = new Label { Bounds=new Rectangle(25,236,365,45), TextAlign=ContentAlignment.MiddleLeft, ForeColor=Desk.Green };
        readonly HashSet<Pin> pins = new HashSet<Pin>();
        readonly TextBox snip=HotkeyBox("区域截图"), pin=HotkeyBox("剪贴板贴图");
        readonly DeskSwitch magnify=Setting("像素放大镜与取色器",7), login=Setting("登录时自动启动",52);
        readonly Label folder=new Label { Bounds=new Rectangle(16,123,340,23), AutoEllipsis=true, ForeColor=Desk.Muted };
        readonly Timer delay = new Timer { Interval = 175 };
        HotKeys keys;
        Overlay overlay;
        readonly ShortcutWindow shortcuts;
        readonly Timer retry = new Timer { Interval = 5000 };

        static DeskSwitch Setting(string name,int y)
        {
            return new DeskSwitch { Text=name, CheckAlign=ContentAlignment.MiddleRight, Bounds=new Rectangle(16,y,438,32) };
        }

        static TextBox HotkeyBox(string label)
        {
            return new TextBox { ReadOnly=true, BackColor=Desk.Field, ForeColor=Desk.Accent, BorderStyle=BorderStyle.None,
                Font=new Font("Microsoft YaHei UI",10,FontStyle.Bold), TextAlign=HorizontalAlignment.Center,
                AccessibleName=label+"快捷键", ShortcutsEnabled=false, TabStop=true, Bounds=new Rectangle(4,8,133,26) };
        }

        static void Line(Control parent,int y)
        {
            parent.Controls.Add(new Panel { BackColor=TrayPanel.Line,Bounds=new Rectangle(16,y,438,1) });
        }

        void ShortcutRow(Control panel,TextBox key,int y,string text,string glyph,Keys original)
        {
            panel.Controls.Add(new Label { Text=glyph, Font=new Font("Segoe MDL2 Assets",14), ForeColor=Desk.Green,
                Bounds=new Rectangle(14,y,28,34),TextAlign=ContentAlignment.MiddleCenter });
            panel.Controls.Add(new Label { Text=text,Bounds=new Rectangle(52,y,117,34),TextAlign=ContentAlignment.MiddleLeft });
            var cap=new DeskCard { BackColor=Desk.Field, Radius=8, Bounds=new Rectangle(175,y,141,34) };
            cap.Controls.Add(key);
            cap.Click+=delegate { key.Focus(); };
            key.Enter+=delegate { cap.BackColor=key.BackColor=Color.FromArgb(42,72,111); };
            key.Leave+=delegate { cap.BackColor=key.BackColor=Desk.Field; };
            var reset=new DeskButton { Text="默认 "+original, Bounds=new Rectangle(330,y,122,34),
                AccessibleName="恢复"+text+"默认按键", ForeColor=Desk.Muted,BackColor=TrayPanel.Hover };
            reset.Click+=delegate { Change(key,new KeyEventArgs(original)); };
            panel.Controls.AddRange(new Control[]{cap,reset});
        }

        void FolderName()
        {
            folder.Text=Directory.Exists(keys.SaveFolder) ? keys.SaveFolder : "沿用系统保存对话框的上次位置";
        }

        public Settings()
        {
            SuspendLayout();
            Text="QuickSnip  ·  截图和贴图";
            FormBorderStyle=FormBorderStyle.FixedSingle;
            MaximizeBox=false;
            ClientSize=new Size(516,527);
            Font=new Font("Microsoft YaHei UI",9.75f);
            StartPosition=FormStartPosition.CenterScreen;
            AutoScaleDimensions=new SizeF(96,96);
            AutoScaleMode=AutoScaleMode.Dpi;

            try
            {
                if (File.Exists(file)) keys = new JavaScriptSerializer().Deserialize<HotKeys>(File.ReadAllText(file));
            }
            catch (Exception e) { Console.Error.WriteLine(e.Message); }
            if (keys == null || !HotKeys.Valid(keys.Snip) || !HotKeys.Valid(keys.Pin) || keys.Snip == keys.Pin) keys = new HotKeys();

            Paint+=(s,e)=>{
                var g=e.Graphics; float scale=g.DpiX/96f;
                g.ScaleTransform(scale,scale);
                g.TextRenderingHint=System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                Desk.Logo(g,23,20,40);
                Desk.Text(g,"QuickSnip",75,14,170,32,20,Desk.Ink,true);
                Desk.Text(g,"截图与贴图",76,43,149,20,12,Desk.Muted);
                Desk.Text(g,"全局快捷键",24,79,141,24,14,Desk.Ink,true);
                Desk.Text(g,"点击按键框后按下新组合键",160,80,330,24,12,Desk.Muted,false,2);
                Desk.Text(g,"通用",24,288,120,23,14,Desk.Ink,true);
                Desk.Text(g,"Enter  复制      Ctrl + T  贴图      Ctrl + S  保存      C  取色      Esc  取消",22,478,472,33,12,Desk.Muted,false,1);
            };
            var start=new DeskButton { Text="开始截图", Primary=true, Bounds=new Rectangle(271,22,106,36) };
            var paste=new DeskButton { Text="立即贴图", Bounds=new Rectangle(385,22,107,36) };
            var keyPanel=new DeskCard { Bounds=new Rectangle(22,112,472,122) };
            ShortcutRow(keyPanel,snip,13,"区域截图","\uE722",Keys.F1);
            Line(keyPanel,60);
            ShortcutRow(keyPanel,pin,73,"剪贴板贴图","\uE718",Keys.F3);
            var prefs=new DeskCard { Bounds=new Rectangle(22,320,472,158) };
            Line(prefs,45); Line(prefs,90);
            var choose=new DeskButton { Text="更改位置", Bounds=new Rectangle(350,107,103,34) };
            choose.Click+=delegate {
                using(var dialog=new FolderBrowserDialog { Description="选择默认截图保存文件夹",SelectedPath=keys.SaveFolder ?? "" })
                {
                    if(dialog.ShowDialog(this)!=DialogResult.OK) return;
                    keys.SaveFolder=dialog.SelectedPath; FolderName(); SaveKeys();
                }
            };
            FolderName();
            prefs.Controls.AddRange(new Control[]{ magnify,login,choose,folder,new Label { Text="截图保存位置",Bounds=new Rectangle(16,101,220,22) } });
            var resetAll=new DeskButton { Text="重置快捷键",BackColor=Desk.Bg, ForeColor=Desk.Accent, Bounds=new Rectangle(393,244,99,31) };
            resetAll.Click+=delegate {
                shortcuts.Snip.Release(); shortcuts.Pin.Release();
                keys.Snip=Keys.F1; keys.Pin=Keys.F3;
                RestoreKeys(); SaveKeys();
            };
            Controls.AddRange(new Control[]{start,paste,keyPanel,status,prefs,resetAll});
            login.Checked=autoStart=LoginEnabled();
            login.Click+=delegate { ToggleLogin(); login.Checked=autoStart; };
            Activated+=delegate { login.Checked=autoStart=LoginEnabled(); };
            Desk.Apply(this);
            ResumeLayout(true);
            magnify.Checked = keys.Magnify;
            shortcuts = new ShortcutWindow(capture => {
                if (capture) CaptureRegion(); else Paste();
            },ToolBridge.Smoke);
            retry.Tick += delegate { RestoreKeys(); };
            RestoreKeys();
            snip.KeyDown += Change;
            pin.KeyDown += Change;
            magnify.CheckedChanged += delegate { keys.Magnify = magnify.Checked; SaveKeys(); };
            start.Click += delegate { CaptureRegion(); };
            paste.Click += delegate { Paste(); };
            delay.Tick += delegate { delay.Stop(); TakeScreenshot(); };
            Disposed += delegate {
                retry.Dispose();
                shortcuts.Dispose();
                delay.Dispose();
                if (overlay != null) overlay.Close();
                foreach (var p in new List<Pin>(pins)) p.Close();
            };
            ToolBridge.Action = command => {
                if (command == "capture") CaptureRegion();
                if (command == "pin") Paste();
                if (command == "refresh") RestoreKeys();
            };
            ToolBridge.Status = () => {
                login.Checked = autoStart = LoginEnabled();
                return shortcuts.Snip.Text + " / " + shortcuts.Pin.Text + " · " + pins.Count + " 张贴图";
            };
            ToolBridge.PaintTray = PaintTray;
        }

        static string Problem(Shortcut slot,Keys desired)
        {
            if (slot.Error == 0) return "";
            return HotKeys.Describe(desired) + " " + Shortcut.Reason(slot.Error) +
                (slot.Active == Keys.None ? "，可从面板操作" : "，暂用 " + slot.Text) + "\r\n";
        }

        void RestoreKeys()
        {
            shortcuts.Snip.Restore(keys.Snip,keys.Pin);
            shortcuts.Pin.Restore(keys.Pin,keys.Snip);
            snip.Text = HotKeys.Describe(keys.Snip);
            pin.Text = HotKeys.Describe(keys.Pin);
            var message = Problem(shortcuts.Snip,keys.Snip) + Problem(shortcuts.Pin,keys.Pin);
            retry.Enabled = message.Length > 0;
            status.ForeColor = retry.Enabled ? Amber : Desk.Green;
            status.Text = retry.Enabled ? message.TrimEnd() : "快捷键已生效，关闭窗口后仍可使用。";
            if (ToolBridge.Popup != null) ToolBridge.Popup.RefreshContent();
        }

        void Change(object sender, KeyEventArgs e)
        {
            e.SuppressKeyPress = true;
            bool capture = sender == snip;
            if (e.KeyCode == Keys.ShiftKey || e.KeyCode == Keys.Menu || e.KeyCode == Keys.ControlKey) return;
            status.ForeColor=Amber;
            if (!HotKeys.Valid(e.KeyData))
            {
                status.Text = "使用功能键，或 Ctrl / Alt 搭配字母、数字、空格等。";
                return;
            }
            if (e.KeyData == (capture ? keys.Pin : keys.Snip))
            {
                status.Text = "截图和贴图需要不同的按键。";
                return;
            }
            int error = (capture ? shortcuts.Snip : shortcuts.Pin).TrySet(e.KeyData);
            if (error != 0)
            {
                status.Text = HotKeys.Describe(e.KeyData) + " " + Shortcut.Reason(error) + "，原按键已保留。";
                return;
            }
            if (capture) keys.Snip = e.KeyData; else keys.Pin = e.KeyData;
            RestoreKeys();
            SaveKeys();
        }

        void SaveKeys()
        {
            if (ToolBridge.Smoke) return;
            try { File.WriteAllText(file, new JavaScriptSerializer().Serialize(keys)); }
            catch (Exception ex) { status.Text = "无法保存设置：" + ex.Message; }
        }

        void CaptureRegion()
        {
            if (ToolBridge.Smoke || overlay != null || delay.Enabled) return;
            if (ToolBridge.Popup != null) ToolBridge.Popup.Dismiss();
            Hide();
            delay.Start();
        }

        void TakeScreenshot()
        {
            Rectangle bounds = SystemInformation.VirtualScreen;
            Bitmap image = null;
            try
            {
                image = new Bitmap(bounds.Width, bounds.Height, System.Drawing.Imaging.PixelFormat.Format24bppRgb);
                using (Graphics g = Graphics.FromImage(image))
                    g.CopyFromScreen(bounds.Location, Point.Empty, bounds.Size, CopyPixelOperation.SourceCopy);
                overlay = new Overlay(bounds, image, keys.Magnify, CreatePin) { SaveFolder=keys.SaveFolder };
                image = null;
                overlay.Disposed += delegate { overlay = null; };
                Desk.Present(overlay);
            }
            catch (Exception ex)
            {
                if (image != null) image.Dispose();
                if (overlay != null) overlay.Dispose();
                MessageBox.Show(ex.Message, "无法截图");
            }
        }

        void CreatePin(Bitmap image, Point location)
        {
            var p = new Pin(image, location);
            pins.Add(p);
            p.Disposed += delegate { pins.Remove(p); };
            Desk.Present(p);
        }

        void Paste()
        {
            if (ToolBridge.Smoke) return;
            if (overlay != null) { overlay.Finish("pin"); return; }
            try
            {
                using (var image = Clipboard.GetImage())
                {
                    if (image == null)
                    {
                        MessageBox.Show("剪贴板中没有图片。", "QuickSnip");
                        return;
                    }
                    var area = Screen.FromPoint(Cursor.Position).WorkingArea;
                    var at = new Point(area.Left + Math.Max(0, (area.Width - image.Width) / 2),
                        area.Top + Math.Max(0, (area.Height - image.Height) / 2));
                    CreatePin(new Bitmap(image), at);
                }
            }
            catch (Exception e) { MessageBox.Show(e.Message, "无法贴图"); }
        }
    }
}
