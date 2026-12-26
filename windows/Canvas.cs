using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Linq;

namespace QuickSnip
{
    enum Tool { Select, Rectangle, Ellipse, Arrow, Brush, Mosaic, Text }
    [Flags] enum Edge { None = 0, Left = 1, Right = 2, Top = 4, Bottom = 8, Body = 16 }

    sealed class Mark
    {
        public Tool Tool;
        public Point A, B;
        public Color Color;
        public string Text;
        public List<Point> Points;

        public void Draw(Graphics g, Bitmap original)
        {
            Rectangle rect = Canvas.Between(A, B);
            if (Tool == Tool.Mosaic)
            {
                if (rect.Width == 0 || rect.Height == 0) return;
                int w = Math.Max(1, rect.Width / 13), h = Math.Max(1, rect.Height / 13);
                using (var tiny = new Bitmap(w, h))
                {
                    using (var sample = Graphics.FromImage(tiny))
                    {
                        sample.InterpolationMode = InterpolationMode.HighQualityBilinear;
                        sample.DrawImage(original, new Rectangle(0, 0, w, h), rect, GraphicsUnit.Pixel);
                    }
                    var state = g.Save();
                    g.InterpolationMode = InterpolationMode.NearestNeighbor;
                    g.PixelOffsetMode = PixelOffsetMode.Half;
                    g.DrawImage(tiny, rect, 0, 0, w, h, GraphicsUnit.Pixel);
                    g.Restore(state);
                }
                return;
            }

            using (var pen = new Pen(Color, 3) { LineJoin = LineJoin.Round })
            {
                switch (Tool)
                {
                    case Tool.Rectangle: g.DrawRectangle(pen, rect); break;
                    case Tool.Ellipse:
                        if (rect.Width > 0 && rect.Height > 0) g.DrawEllipse(pen, rect);
                        break;
                    case Tool.Arrow:
                        if (A == B) return;
                        using (var cap = new AdjustableArrowCap(4, 5))
                        {
                            pen.CustomEndCap = cap;
                            g.DrawLine(pen, A, B);
                        }
                        break;
                    case Tool.Brush:
                        if (Points.Count > 1) g.DrawLines(pen, Points.ToArray());
                        break;
                    case Tool.Text:
                        using (var font = new Font("Microsoft YaHei UI", 22, FontStyle.Bold, GraphicsUnit.Pixel))
                        using (var brush = new SolidBrush(Color)) g.DrawString(Text, font, brush, A);
                        break;
                }
            }
        }
    }

    sealed class Canvas : IDisposable
    {
        public readonly Bitmap Image;
        public readonly Rectangle Bounds;
        public readonly List<Mark> Marks = new List<Mark>();
        public Rectangle Area;

        public Canvas(Bitmap source)
        {
            Image = source;
            Bounds = new Rectangle(Point.Empty, source.Size);
        }

        public void Dispose() { Image.Dispose(); }

        public static Rectangle Between(Point a, Point b)
        {
            return Rectangle.FromLTRB(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Max(a.X, b.X), Math.Max(a.Y, b.Y));
        }

        public static int Clamp(int x, int min, int max)
        {
            return Math.Max(min, Math.Min(x, max));
        }

        public Point Inside(Point p)
        {
            return new Point(Clamp(p.X, 0, Image.Width - 1), Clamp(p.Y, 0, Image.Height - 1));
        }

        public string Hex(Point p)
        {
            Point actual = Inside(p);
            return "#" + (Image.GetPixel(actual.X, actual.Y).ToArgb() & 0xFFFFFF).ToString("X6");
        }

        public Edge Hit(Point p)
        {
            if (Area.IsEmpty || !Rectangle.Inflate(Area, 7, 7).Contains(p)) return Edge.None;
            Edge edge = Edge.None;
            if (Math.Abs(p.X - Area.Left) <= 6) edge |= Edge.Left;
            else if (Math.Abs(p.X - Area.Right) <= 6) edge |= Edge.Right;
            if (Math.Abs(p.Y - Area.Top) <= 6) edge |= Edge.Top;
            else if (Math.Abs(p.Y - Area.Bottom) <= 6) edge |= Edge.Bottom;
            return edge == Edge.None ? Edge.Body : edge;
        }

        public void Adjust(Rectangle original, Edge edge, int dx, int dy)
        {
            if (edge == Edge.Body)
            {
                Area = new Rectangle(Clamp(original.Left + dx, 0, Image.Width - original.Width),
                    Clamp(original.Top + dy, 0, Image.Height - original.Height), original.Width, original.Height);
                return;
            }
            int l = original.Left, t = original.Top, r = original.Right, b = original.Bottom;
            if ((edge & Edge.Left) != 0) l = Clamp(l + dx, 0, r - 1);
            if ((edge & Edge.Right) != 0) r = Clamp(r + dx, l + 1, Image.Width);
            if ((edge & Edge.Top) != 0) t = Clamp(t + dy, 0, b - 1);
            if ((edge & Edge.Bottom) != 0) b = Clamp(b + dy, t + 1, Image.Height);
            Area = Rectangle.FromLTRB(l, t, r, b);
        }

        public void Render(Graphics g, Mark draft)
        {
            var state = g.Save();
            g.SetClip(Area, CombineMode.Intersect);
            g.DrawImageUnscaled(Image, Point.Empty);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            foreach (var mark in Marks) mark.Draw(g, Image);
            if (draft != null) draft.Draw(g, Image);
            g.Restore(state);
        }

        public Bitmap Crop()
        {
            var cut = new Bitmap(Area.Width, Area.Height, PixelFormat.Format24bppRgb);
            using (var g = Graphics.FromImage(cut))
            {
                g.TranslateTransform(-Area.X, -Area.Y);
                Render(g, null);
            }
            return cut;
        }

        public static int Test()
        {
            using (var canvas = new Canvas(new Bitmap(200, 150)))
            {
                using (var g = Graphics.FromImage(canvas.Image))
                {
                    g.Clear(Color.Navy);
                    g.FillRectangle(Brushes.White, 30, 20, 50, 70);
                }
                if (canvas.Hex(new Point(-3, -9)) != "#000080") return 1;
                canvas.Area = Between(new Point(130, 120), new Point(30, 20));
                if (canvas.Hit(new Point(30, 20)) != (Edge.Top | Edge.Left)) return 2;
                canvas.Adjust(canvas.Area, Edge.Body, 500, -100);
                if (canvas.Area.X != 100 || canvas.Area.Y != 0) return 3;
                canvas.Adjust(canvas.Area, Edge.Left | Edge.Bottom, -70, 1000);
                if (canvas.Area.Left != 30 || canvas.Area.Bottom != 150) return 4;
                using (var result = canvas.Crop())
                {
                    if (result.Size != canvas.Area.Size || result.GetPixel(0, 20).ToArgb() != Color.White.ToArgb() ||
                        result.GetPixel(50, 20).ToArgb() != Color.Navy.ToArgb()) return 5;
                }
                foreach (Tool t in Enum.GetValues(typeof(Tool)))
                {
                    var mark = new Mark { Tool = t, Color = Color.Red, A = new Point(49, 39),
                        B = new Point(100, 79), Points = new List<Point> { new Point(60, 33), new Point(70, 52) },
                        Text = "截图" };
                    canvas.Marks.Add(mark);
                    using (var result = canvas.Crop())
                    {
                        if (t == Tool.Rectangle && result.GetPixel(19, 39).R < 230) return 6;
                        if (t == Tool.Mosaic && result.GetPixel(22, 43).ToArgb() != Color.White.ToArgb()) return 7;
                    }
                }
            }
            Console.WriteLine("Color, crop, resizing, redraw and annotation tests passed.");
            return 0;
        }
    }
}
