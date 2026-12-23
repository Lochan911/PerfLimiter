// One line over time. A missing reading leaves a gap; it is never drawn as zero.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Input;
using System.Windows.Media;

namespace PerfLimiter.Ui
{
    internal sealed class Graph : FrameworkElement
    {
        readonly History data; readonly string title, brush, unit; readonly double fixedTop; History.Point[] shown = new History.Point[0]; double end; bool hour; double pointer = -1;
        internal bool Hour { get => hour; set { hour = value; Refresh(end); } }
        internal Graph(History history, string name, string color, string unitText, double top = 100)
        { data = history; title = name; brush = color; unit = unitText; fixedTop = top; Height = 76; ClipToBounds = true; SnapsToDevicePixels = true; Refresh(0); }
        internal void Refresh(double now)
        {
            end = now; shown = data.Get(hour); string v = shown.Length == 0 || double.IsNaN(shown[shown.Length - 1].Value) ? "no reading" : shown[shown.Length - 1].Value.ToString("0") + unit;
            AutomationProperties.SetName(this, title + " history, now " + v); InvalidateVisual();
        }
        protected override void OnMouseMove(MouseEventArgs e) { pointer = e.GetPosition(this).X; InvalidateVisual(); }
        protected override void OnMouseLeave(MouseEventArgs e) { pointer = -1; InvalidateVisual(); }
        protected override void OnRender(DrawingContext d)
        {
            double w = ActualWidth, h = ActualHeight; if (w < 8 || h < 8) return;
            d.DrawRectangle(Brushes.Transparent, null, new Rect(0, 0, w, h));
            var ink = (Brush)FindResource(brush); var faint = new Pen((Brush)FindResource("Line"), 1); double span = hour ? 3600 : 120;
            for (int i = 0; i <= 2; i++) { double y = Math.Round((h - 2) * i / 2) + .5; d.DrawLine(faint, new Point(0, y), new Point(w, y)); }
            double top = fixedTop > 0 ? fixedTop : Math.Max(10, Math.Ceiling(shown.Where(p => !double.IsNaN(p.Value)).Select(p => p.Value).DefaultIfEmpty(0).Max() * 1.15 / 10) * 10);
            Point At(History.Point p) => new(w - (end - p.At) / span * w, h - 1 - Math.Min(1, Math.Max(0, p.Value / top)) * (h - 4));
            var parts = new List<List<Point>>(); List<Point> run = null;
            foreach (var p in shown) { if (double.IsNaN(p.Value)) { run = null; continue; } if (run == null) parts.Add(run = new List<Point>()); run.Add(At(p)); }
            var line = new Pen(ink, 1.8) { LineJoin = PenLineJoin.Round, StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
            var c = ((SolidColorBrush)ink).Color; var fill = new LinearGradientBrush(Color.FromArgb(64, c.R, c.G, c.B), Color.FromArgb(0, c.R, c.G, c.B), 90);
            foreach (var part in parts)
            {
                if (part.Count == 1) { d.DrawEllipse(ink, null, part[0], 1.5, 1.5); continue; }
                var under = new StreamGeometry(); using (var g = under.Open()) { g.BeginFigure(new Point(part[0].X, h), true, true); g.PolyLineTo(part, false, false); g.LineTo(new Point(part[part.Count - 1].X, h), false, false); }
                var over = new StreamGeometry(); using (var g = over.Open()) { g.BeginFigure(part[0], false, false); g.PolyLineTo(part.Skip(1).ToList(), true, true); }
                d.DrawGeometry(fill, null, under); d.DrawGeometry(null, line, over);
            }
            if (pointer < 0 || shown.Length == 0) return;
            var near = shown.OrderBy(p => Math.Abs(At(p).X - pointer)).First(); if (double.IsNaN(near.Value) || Math.Abs(At(near).X - pointer) > 24) return;
            var at = At(near); d.DrawLine(new Pen((Brush)FindResource("Text2"), 1), new Point(at.X, 0), new Point(at.X, h)); d.DrawEllipse(ink, null, at, 3.5, 3.5);
            double ago = end - near.At; string when = ago < 1.5 ? "now" : ago < 90 ? $"{ago:0} s ago" : $"{ago / 60:0} min ago";
            var t = new FormattedText($"{near.Value:0.#}{unit}  {when}", System.Globalization.CultureInfo.CurrentCulture, FlowDirection.LeftToRight, new Typeface("Segoe UI"), 12, (Brush)FindResource("Text"), VisualTreeHelper.GetDpi(this).PixelsPerDip);
            double x = Math.Max(0, Math.Min(w - t.Width - 10, at.X + 6)); d.DrawRoundedRectangle((Brush)FindResource("Raised"), null, new Rect(x, 2, t.Width + 10, t.Height + 4), 3, 3); d.DrawText(t, new Point(x + 5, 4));
        }
    }
}
