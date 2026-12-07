using System.Globalization;
using System.Windows;
using System.Windows.Media;
using System.Windows.Input;
using System.Text.Json.Nodes;

namespace AnaLine.Radio;

internal sealed class TransmitSpectrum : FrameworkElement
{
    private static readonly Brush Background = Frozen(0x06, 0x0d, 0x17);
    private static readonly Pen Grid = MakePen(Frozen(0x23, 0x39, 0x4a));
    private readonly Pen trace;
    private float[] values = [];

    public TransmitSpectrum(Brush? accent = null) => trace = MakePen(accent ?? Frozen(0x53, 0xdd, 0xbf));

    public void Push(ReadOnlySpan<float> data)
    {
        if (data.IsEmpty && values.Length == 0) return;
        values = data.ToArray();
        InvalidateVisual();
    }

    protected override void OnRender(DrawingContext draw)
    {
        double w = ActualWidth, h = ActualHeight;
        if (w <= 0 || h <= 0) return;
        draw.DrawRectangle(Background, null, new Rect(0, 0, w, h));
        draw.DrawLine(Grid, new Point(0, h / 2), new Point(w, h / 2));
        draw.DrawLine(Grid, new Point(w / 2, 0), new Point(w / 2, h));
        if (values.Length < 2) return;
        var geometry = new StreamGeometry();
        using (var context = geometry.Open())
        {
            Point PointAt(int index) => new(
                w * Math.Clamp((float.IsFinite(values[index]) ? values[index] + 108 : 0) / 108, 0, 1),
                h * (1 - (double)index / (values.Length - 1)));
            context.BeginFigure(PointAt(0), false, false);
            for (int index = 1; index < values.Length; index++) context.LineTo(PointAt(index), true, false);
        }
        geometry.Freeze();
        draw.DrawGeometry(null, trace, geometry);
    }

    internal static Brush Frozen(byte r, byte g, byte b)
    {
        var brush = new SolidColorBrush(Color.FromRgb(r, g, b));
        brush.Freeze();
        return brush;
    }

    internal static Pen MakePen(Brush brush)
    {
        var pen = new Pen(brush, 1);
        pen.Freeze();
        return pen;
    }
}

internal sealed class AudioWaveform : FrameworkElement
{
    private static readonly Brush Back = TransmitSpectrum.Frozen(6, 13, 23);
    private static readonly Pen Grid = TransmitSpectrum.MakePen(TransmitSpectrum.Frozen(45, 70, 90));
    private static readonly Pen Signal = TransmitSpectrum.MakePen(TransmitSpectrum.Frozen(83, 221, 191));
    private float[] values = [];

    public void Push(ReadOnlySpan<float> samples)
    {
        values = samples.ToArray();
        InvalidateVisual();
    }

    protected override void OnRender(DrawingContext draw)
    {
        double w = ActualWidth, h = ActualHeight;
        if (w <= 0 || h <= 0) return;
        draw.DrawRectangle(Back, null, new Rect(0, 0, w, h));
        draw.DrawLine(Grid, new Point(0, h / 2), new Point(w, h / 2));
        if (values.Length < 2) return;
        var path = new StreamGeometry();
        using (var ctx = path.Open())
        {
            Point At(int i) => new(w * i / (values.Length - 1), h * (0.5 - 0.45 * Math.Clamp(values[i], -1, 1)));
            ctx.BeginFigure(At(0), false, false);
            for (int i = 1; i < values.Length; i++) ctx.LineTo(At(i), true, false);
        }
        path.Freeze();
        draw.DrawGeometry(null, Signal, path);
    }
}

internal sealed class PropagationMap : FrameworkElement
{
    private sealed record Pin(JsonObject Node, string Label, Brush Color, string X, string Y, double MinHeight, double MaxHeight);
    private static readonly Brush Back = TransmitSpectrum.Frozen(6, 13, 23);
    private static readonly Brush Rx = TransmitSpectrum.Frozen(252, 178, 94);
    private static readonly Brush Probe = TransmitSpectrum.Frozen(174, 223, 238);
    private static readonly Pen Grid = TransmitSpectrum.MakePen(TransmitSpectrum.Frozen(45, 70, 90));
    private static readonly Pen Link = TransmitSpectrum.MakePen(TransmitSpectrum.Frozen(51, 105, 120));
    private Pin? drag;
    private (double Span, double Height) frozen;
    public RadioSession? Scene { get; set; }
    public bool AutoFit { get; set; } = true;
    public event Action? StationMoved;
    public Func<int, Brush>? TxColor { get; set; }
    public Func<int, Brush>? JamColor { get; set; }
    public Func<JsonObject, bool>? CanDrag { get; set; }

    private bool TwoD => Scene?.Settings["propagation"]?["dimension"]?.GetValue<string>() == "2D";

    private IEnumerable<Pin> Pins()
    {
        if (Scene == null) yield break;
        var soloed = Scene.Soloed;
        for (int i = 0; i < Scene.Transmitters.Count; i++)
        {
            var station = Scene.Transmitters[i]!.AsObject();
            string id = station["id"]!.GetValue<string>();
            if (soloed.Count == 0 ? station["enabled"]!.GetValue<bool>() : soloed.Contains(id))
                yield return new(station, $"T{i + 1}", TxColor?.Invoke(i) ?? Probe, "positionKm", "positionYKm", 2, 300);
        }
        var jammers = Scene.Settings["interferers"]?.AsArray() ?? [];
        for (int i = 0; i < jammers.Count; i++)
        {
            var jam = jammers[i]!.AsObject();
            if (jam["enabled"]!.GetValue<bool>())
                yield return new(jam, $"J{i + 1}", JamColor?.Invoke(i) ?? Rx, "positionKm", "positionYKm", 2, 300);
        }
        for (int i = 0; i < Scene.Receivers.Count; i++)
            yield return new(Scene.Receivers[i]!.AsObject(), $"R{i + 1}", Rx, "positionKm", "positionYKm", 2, 150);
        if (Scene.Settings["panoramaProbe"] is JsonObject probe && probe["enabled"]?.GetValue<bool>() == true)
            yield return new(probe, "P", Probe, "positionKm", "positionYKm", 2, 300);
    }

    private (double Span, double Height) Scale(IEnumerable<Pin> points)
    {
        if (drag != null) return frozen;
        if (!AutoFit) return (10, 350);
        double extent = 1.2, height = 40;
        foreach (var pin in points)
        {
            extent = Math.Max(extent, Math.Abs(Value(pin.Node, pin.X)));
            if (TwoD) extent = Math.Max(extent, Math.Abs(Value(pin.Node, pin.Y)));
            height = Math.Max(height, Value(pin.Node, "heightM"));
        }
        double needed = extent * 1.45;
        return (needed <= 2 ? 2 : needed <= 4 ? 4 : needed <= 6 ? 6 : 10, Math.Max(85, height * 1.55));
    }

    private Rect Bounds => new(14, 10, Math.Max(1, ActualWidth - 28), Math.Max(1, ActualHeight - 27));
    private static double Value(JsonNode? node, string key) => node?[key]?.GetValue<double>() ?? 0;

    private Point Position(Pin pin, (double Span, double Height) scale)
    {
        var b = Bounds;
        double x = Value(pin.Node, pin.X);
        double y = TwoD ? .5 - Value(pin.Node, pin.Y) / (2 * scale.Span)
            : 1 - Value(pin.Node, "heightM") / scale.Height;
        return new Point(b.Left + b.Width * (.5 + x / (2 * scale.Span)), b.Top + b.Height * y);
    }

    protected override void OnRender(DrawingContext drawing)
    {
        if (ActualWidth <= 0 || ActualHeight <= 0) return;
        drawing.DrawRectangle(Back, null, new Rect(0, 0, ActualWidth, ActualHeight));
        var b = Bounds;
        var points = Pins().ToArray();
        var scale = Scale(points);
        double dpi = VisualTreeHelper.GetDpi(this).PixelsPerDip;
        for (int division = 0; division <= 4; division++)
        {
            double x = b.Left + b.Width * division / 4;
            double y = b.Top + b.Height * division / 4;
            drawing.DrawLine(Grid, new Point(x, b.Top), new Point(x, b.Bottom));
            drawing.DrawLine(Grid, new Point(b.Left, y), new Point(b.Right, y));
            Label($"{scale.Span * (division / 2.0 - 1):0.#}", new Point(x - 5, b.Bottom + 2), Probe);
        }
        var prop = Scene?.Settings["propagation"];
        if (prop?["ridgeEnabled"]?.GetValue<bool>() == true)
        {
            double x = b.Left + b.Width * (.5 + Value(prop, "ridgePositionXKm") / (2 * scale.Span));
            if (TwoD)
            {
                double y = b.Top + b.Height * (.5 - Value(prop, "ridgePositionYKm") / (2 * scale.Span));
                double radius = b.Width * Value(prop, "ridgeRadiusKm") / (2 * scale.Span);
                drawing.DrawEllipse(null, Grid, new Point(x, y), radius, radius);
            }
            else drawing.DrawLine(Link, new Point(x, b.Bottom),
                new Point(x, b.Top + b.Height * Math.Max(0, 1 - Value(prop, "ridgeHeightM") / scale.Height)));
        }
        var target = points.FirstOrDefault(pin => pin.Label.StartsWith('R'));
        if (target != null)
            foreach (var pin in points.Where(pin => !pin.Label.StartsWith('R')))
                drawing.DrawLine(Link, Position(pin, scale), Position(target, scale));
        foreach (var pin in points)
        {
            Point point = Position(pin, scale);
            if (!TwoD) drawing.DrawLine(Grid, point, new Point(point.X, b.Bottom));
            drawing.DrawEllipse(pin.Color, null, point, 3, 3);
            Label(pin.Label, new Point(point.X + 4, point.Y - 10), pin.Color);
        }
        Label(TwoD ? "km · X/Y" : "km · terrain profile", new Point(Math.Max(b.Left, b.Right - 90), 0), Probe);

        void Label(string text, Point point, Brush color) => drawing.DrawText(new FormattedText(text,
            CultureInfo.InvariantCulture, FlowDirection.LeftToRight, new Typeface("Consolas"), 9, color, dpi), point);
    }

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs args)
    {
        var points = Pins().ToArray();
        var scale = Scale(points);
        Point click = args.GetPosition(this);
        var nearest = points.OrderBy(pin => (click - Position(pin, scale)).LengthSquared).FirstOrDefault();
        if (nearest == null || (click - Position(nearest, scale)).Length > 13) return;
        frozen = scale;
        if (CanDrag?.Invoke(nearest.Node) == false) return;
        drag = nearest;
        CaptureMouse();
        args.Handled = true;
    }

    protected override void OnMouseMove(MouseEventArgs args)
    {
        if (drag == null || !IsMouseCaptured) return;
        var b = Bounds;
        var at = args.GetPosition(this);
        drag.Node[drag.X] = Math.Round(Math.Clamp(((at.X - b.Left) / b.Width - .5) * frozen.Span * 2, -10, 10), 2);
        if (TwoD)
            drag.Node[drag.Y] = Math.Round(Math.Clamp((.5 - (at.Y - b.Top) / b.Height) * frozen.Span * 2, -10, 10), 2);
        else
            drag.Node["heightM"] = Math.Round(Math.Clamp((1 - (at.Y - b.Top) / b.Height) * frozen.Height, drag.MinHeight, drag.MaxHeight));
        StationMoved?.Invoke();
        InvalidateVisual();
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs args)
    {
        if (drag == null) return;
        ReleaseMouseCapture();
        args.Handled = true;
    }

    protected override void OnLostMouseCapture(MouseEventArgs args)
    {
        drag = null;
        InvalidateVisual();
    }
}

