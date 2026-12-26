using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Collections.Generic;
using System.Windows.Forms;

namespace QuickSnip
{
    sealed class Overlay : Form
    {
        internal string SaveFolder {get;set;}
        readonly Canvas canvas;
        readonly Action<Bitmap, Point> pin;
        readonly bool magnify;
        readonly Rectangle desktop;
        readonly Font labels = new Font("Microsoft YaHei UI", 14, FontStyle.Regular, GraphicsUnit.Pixel);
        readonly string[] buttons = { "选区", "矩形", "椭圆", "箭头", "画笔", "打码", "文字", "色彩", "撤销", "贴图", "保存", "取消", "复制" };
        const int ButtonWidth = 49, ButtonHeight = 38;
        Rectangle bar;
        Tool tool;
        Color ink = Color.FromArgb(238, 56, 73);
        Mark draft;
        Point anchor, mouse;
        Edge edge;
        Rectangle initial;
        bool dragging, busy;

        public Overlay(Rectangle bounds, Bitmap source, bool magnify, Action<Bitmap, Point> pin)
        {
            desktop = bounds;
            canvas = new Canvas(source);
            this.pin = pin;
            this.magnify = magnify;
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            TopMost = true;
            ShowInTaskbar = false;
            DoubleBuffered = true;
            AutoScaleMode = AutoScaleMode.None;
            Cursor = Cursors.Cross;
            Bounds = bounds;
            mouse = new Point(Cursor.Position.X - bounds.X, Cursor.Position.Y - bounds.Y);
            Shown += delegate { Bounds = desktop; Activate(); };
            Disposed += delegate { labels.Dispose(); canvas.Dispose(); };
        }

        Rectangle MonitorAt(Point p)
        {
            var r = Screen.FromPoint(new Point(desktop.X + p.X, desktop.Y + p.Y)).Bounds;
            r.Offset(-desktop.X, -desktop.Y);
            return r;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.DrawImageUnscaled(canvas.Image, Point.Empty);
            using (var shade = new SolidBrush(Color.FromArgb(110, 0, 0, 0))) g.FillRectangle(shade, canvas.Bounds);
            var r = canvas.Area;
            if (r.Width > 0 && r.Height > 0)
            {
                canvas.Render(g, draft);
                using (var stroke = new Pen(Color.DeepSkyBlue, 2)) g.DrawRectangle(stroke, Rectangle.Inflate(r, 1, 1));
                foreach (int x in new[] { r.Left, r.Left + r.Width / 2, r.Right })
                foreach (int y in new[] { r.Top, r.Top + r.Height / 2, r.Bottom })
                    if (x != r.Left + r.Width / 2 || y != r.Top + r.Height / 2)
                    {
                        g.FillRectangle(Brushes.DeepSkyBlue, x - 4, y - 4, 9, 9);
                        g.DrawRectangle(Pens.White, x - 4, y - 4, 9, 9);
                    }
                int labelY = r.Top > 34 ? r.Top - 32 : r.Top + 6;
                g.FillRectangle(Brushes.Black, r.Left, labelY, 139, 26);
                g.DrawString(r.Width + " × " + r.Height, labels, Brushes.White, r.Left + 6, labelY + 3);
            }
            if (!r.IsEmpty && !dragging) DrawTools(g);
            else if (magnify && draft == null && edge == Edge.None) Magnify(g);
        }

        void DrawTools(Graphics g)
        {
            Rectangle r = canvas.Area;
            Rectangle screen = MonitorAt(new Point(r.Right - 1, r.Bottom - 1));
            int width = buttons.Length * ButtonWidth;
            int top = r.Bottom + 12;
            if (top + ButtonHeight > screen.Bottom)
                top = r.Top >= screen.Top + ButtonHeight + 12 ? r.Top - 12 - ButtonHeight : screen.Bottom - ButtonHeight - 12;
            bar = new Rectangle(Canvas.Clamp(r.Right - width, screen.Left, screen.Right - width), top, width, ButtonHeight);
            Desk.Box(g,bar.X,bar.Y,bar.Width,bar.Height,9,Desk.Bg);
            using (var center = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center })
            for (int i = 0; i < buttons.Length; i++)
            {
                var cell = new Rectangle(bar.Left + i * ButtonWidth, bar.Top, ButtonWidth, ButtonHeight);
                if (i == (int)tool || i == 12) Desk.Box(g,cell.X+2,cell.Y+3,cell.Width-4,cell.Height-6,7,Desk.Blue);
                else if (cell.Contains(mouse)) Desk.Box(g,cell.X+2,cell.Y+3,cell.Width-4,cell.Height-6,7,Desk.Rim);
                if (i == 7)
                    using (var fill = new SolidBrush(ink)) g.FillEllipse(fill, cell.Left + 15, cell.Top + 9, 20, 20);
                else g.DrawString(buttons[i], labels, Brushes.White, cell, center);
            }
        }

        void Magnify(Graphics g)
        {
            var monitor = MonitorAt(mouse);
            int x = mouse.X + 190 < monitor.Right ? mouse.X + 18 : mouse.X - 183;
            int y = mouse.Y + 176 < monitor.Bottom ? mouse.Y + 18 : mouse.Y - 170;
            var state = g.Save();
            g.FillRectangle(Brushes.Black, x - 1, y - 1, 166, 152);
            g.InterpolationMode = InterpolationMode.NearestNeighbor;
            g.PixelOffsetMode = PixelOffsetMode.Half;
            g.DrawImage(canvas.Image, new Rectangle(x + 2, y + 2, 160, 96), mouse.X - 10, mouse.Y - 6, 20, 12, GraphicsUnit.Pixel);
            g.DrawRectangle(Pens.DeepSkyBlue, x + 81, y + 49, 9, 9);
            g.Restore(state);
            string coords = (desktop.X + mouse.X) + ", " + (desktop.Y + mouse.Y);
            g.DrawString(coords + "\n" + canvas.Hex(mouse) + "   C 复制", labels, Brushes.White, x + 8, y + 102);
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            if (busy) return;
            if (e.Button == MouseButtons.Right) { Close(); return; }
            if (e.Button != MouseButtons.Left) return;
            mouse = anchor = e.Location;
            if (!canvas.Area.IsEmpty && bar.Contains(mouse))
            {
                int i = (mouse.X - bar.Left) / ButtonWidth;
                if (i < 7) tool = (Tool)i;
                else if (i == 7) PickColor();
                else if (i == 8) Undo();
                else if (i == 9) Finish("pin");
                else if (i == 10) Finish("save");
                else if (i == 11) Close();
                else Finish("copy");
                if (!IsDisposed) Invalidate();
                return;
            }
            if (e.Clicks > 1 && tool == Tool.Select && canvas.Area.Contains(mouse)) { Finish("copy"); return; }
            initial = canvas.Area;
            edge = canvas.Hit(mouse);
            if (tool != Tool.Select && initial.Contains(mouse))
            {
                draft = new Mark { Tool = tool, Color = ink, A = mouse, B = mouse, Points = new List<Point> { mouse } };
                if (tool == Tool.Text) { AddText(); return; }
            }
            else if (edge == Edge.None)
            {
                canvas.Marks.Clear();
                tool = Tool.Select;
                canvas.Area = Rectangle.Empty;
            }
            dragging = true;
            if (Visible) Capture = true;
            Invalidate();
        }

        void PickColor()
        {
            busy = true;
            try
            {
                using (var picker = new ColorDialog { Color = ink, FullOpen = true })
                    if (picker.ShowDialog(this) == DialogResult.OK) ink = picker.Color;
            }
            finally { busy = false; }
        }

        void AddText()
        {
            busy = true;
            try
            {
                using (var prompt = new Form { Text = "输入标注文字", ClientSize = new Size(336, 148), TopMost = true,
                    StartPosition = FormStartPosition.CenterParent, Font = new Font("Microsoft YaHei UI", 10),
                    FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false })
                {
                    var input = new TextBox { Multiline = true, Bounds = new Rectangle(12, 12, 312, 78) };
                    var accept = new DeskButton { Primary=true, Text = "添加", Bounds = new Rectangle(215, 103, 106, 34), DialogResult = DialogResult.OK };
                    prompt.Controls.AddRange(new Control[] { input, accept });
                    prompt.AcceptButton = accept;
                    var cancel=new DeskButton { Text="取消", Bounds=new Rectangle(98,103,106,34), DialogResult=DialogResult.Cancel };
                    prompt.CancelButton=cancel; prompt.Controls.Add(cancel);
                    prompt.AutoScaleDimensions=new SizeF(96,96); prompt.AutoScaleMode=AutoScaleMode.Dpi;
                    Desk.Apply(prompt);
                    if (prompt.ShowDialog(this) == DialogResult.OK && !String.IsNullOrWhiteSpace(input.Text))
                    {
                        draft.Text = input.Text;
                        canvas.Marks.Add(draft);
                    }
                }
            }
            finally { draft = null; busy = false; Invalidate(); }
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            mouse = canvas.Inside(e.Location);
            if (!dragging)
            {
                var hit = canvas.Hit(mouse);
                if (!canvas.Area.IsEmpty && bar.Contains(mouse)) Cursor = Cursors.Hand;
                else if (tool != Tool.Select && canvas.Area.Contains(mouse)) Cursor = Cursors.Cross;
                else if (hit == Edge.Body) Cursor = Cursors.SizeAll;
                else if (hit == Edge.Top || hit == Edge.Bottom) Cursor = Cursors.SizeNS;
                else if (hit == Edge.Left || hit == Edge.Right) Cursor = Cursors.SizeWE;
                else if (hit == (Edge.Left | Edge.Top) || hit == (Edge.Right | Edge.Bottom)) Cursor = Cursors.SizeNWSE;
                else if (hit != Edge.None) Cursor = Cursors.SizeNESW;
                else Cursor = Cursors.Cross;
            }
            else if (draft != null)
            {
                draft.B = mouse;
                if (draft.Tool == Tool.Brush) draft.Points.Add(mouse);
            }
            else if (edge == Edge.None)
            {
                var r = Canvas.Between(anchor, mouse);
                canvas.Area = new Rectangle(r.Left, r.Top, r.Width + 1, r.Height + 1);
            }
            else canvas.Adjust(initial, edge, mouse.X - anchor.X, mouse.Y - anchor.Y);
            Invalidate();
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            if (!dragging || e.Button != MouseButtons.Left) return;
            OnMouseMove(e);
            dragging = false;
            if (Visible) Capture = false;
            if (draft != null && draft.A != draft.B) canvas.Marks.Add(draft);
            draft = null;
            edge = Edge.None;
            Invalidate();
        }

        protected override bool ProcessCmdKey(ref Message msg, Keys key)
        {
            if (busy) return true;
            if (key == Keys.Escape) { Close(); return true; }
            if (dragging) return true;
            if (canvas.Area.IsEmpty && key == Keys.C)
            {
                try { Clipboard.SetText(canvas.Hex(mouse)); Close(); }
                catch (Exception ex) { Error(ex); }
                return true;
            }
            if (key == (Keys.Control | Keys.A)) { canvas.Area = canvas.Bounds; Invalidate(); return true; }
            if (canvas.Area.IsEmpty) return base.ProcessCmdKey(ref msg, key);
            if (key == (Keys.Control | Keys.C) || key == Keys.Enter) Finish("copy");
            else if (key == (Keys.Control | Keys.T) || key == Keys.F3) Finish("pin");
            else if (key == (Keys.Control | Keys.S)) Finish("save");
            else if (key == (Keys.Control | Keys.Z)) Undo();
            else
            {
                int n = (key & Keys.Shift) != 0 ? 10 : 1;
                Keys code = key & Keys.KeyCode;
                int dx = code == Keys.Left ? -n : code == Keys.Right ? n : 0;
                int dy = code == Keys.Up ? -n : code == Keys.Down ? n : 0;
                if (dx == 0 && dy == 0) return base.ProcessCmdKey(ref msg, key);
                canvas.Adjust(canvas.Area, Edge.Body, dx, dy);
                Invalidate();
            }
            return true;
        }

        void Undo()
        {
            if (canvas.Marks.Count > 0) canvas.Marks.RemoveAt(canvas.Marks.Count - 1);
            Invalidate();
        }

        void Error(Exception e) { MessageBox.Show(this, e.Message, "QuickSnip", MessageBoxButtons.OK, MessageBoxIcon.Warning); }

        public void Finish(string action)
        {
            if (busy || dragging || canvas.Area.IsEmpty) return;
            busy = true;
            try
            {
                using (var image = canvas.Crop())
                {
                    if (action == "pin") pin(new Bitmap(image), PointToScreen(canvas.Area.Location));
                    else if (action == "save")
                    {
                        using (var save = new SaveFileDialog { Filter = "PNG 图片|*.png", FileName = DateTime.Now.ToString("'QuickSnip_'yyyyMMdd_HHmmss'.png'") })
                        {
                            if (System.IO.Directory.Exists(SaveFolder)) save.InitialDirectory=SaveFolder;
                            if (save.ShowDialog(this) != DialogResult.OK) return;
                            image.Save(save.FileName, ImageFormat.Png);
                        }
                    }
                    else Clipboard.SetImage(image);
                }
                Close();
            }
            catch (Exception e) { Error(e); }
            finally { busy = false; }
        }

        // Exercise the real event path on a synthetic, never-shown desktop.
        internal static int Test()
        {
            Size pinned = Size.Empty;
            using (var overlay = new Overlay(new Rectangle(0, 0, 800, 600), new Bitmap(800, 600), true,
                (image,location) => { pinned = image.Size; image.Dispose(); }))
            using (var bitmap = new Bitmap(800, 600))
            using (var graphics = Graphics.FromImage(bitmap))
            using (var e = new PaintEventArgs(graphics, overlay.ClientRectangle))
            {
                var button = MouseButtons.Left;
                overlay.OnPaint(e);
                overlay.OnMouseDown(new MouseEventArgs(button, 1, 150, 100, 0));
                overlay.OnMouseUp(new MouseEventArgs(button, 1, 450, 300, 0));
                overlay.OnPaint(e);
                if (overlay.canvas.Area != new Rectangle(150, 100, 301, 201)) return 9;
                Rectangle toolbar = overlay.bar;
                overlay.OnMouseDown(new MouseEventArgs(button, 1, toolbar.Left + 60, toolbar.Top + 2, 0));
                overlay.OnMouseDown(new MouseEventArgs(button, 1, 175, 150, 0));
                overlay.OnMouseUp(new MouseEventArgs(button, 1, 275, 200, 0));
                overlay.OnPaint(e);
                if (overlay.canvas.Marks.Count != 1 || overlay.canvas.Marks[0].Tool != Tool.Rectangle) return 10;
                overlay.Undo();
                if (overlay.canvas.Marks.Count != 0) return 11;
                Message key = new Message();
                if (!overlay.ProcessCmdKey(ref key,Keys.F3) || pinned != new Size(301,201)) return 13;
            }
            return 0;
        }
    }
}
