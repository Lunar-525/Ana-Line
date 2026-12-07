using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Windows.Foundation;
using Windows.Graphics.DirectX;
using Windows.UI;

namespace AnaLine.Radio;

internal sealed class Waterfall : IDisposable
{
    private const int Width = 512;
    private const int Height = 160;
    private static readonly Color Background = Color.FromArgb(255, 6, 13, 23);
    private readonly byte[] blank = new byte[Width * Height * 4];
    private readonly byte[] row = new byte[Width * 4];
    private CanvasBitmap? bitmap;
    private float[]? pending;
    private int next;
    private bool clear;
    public CanvasControl Canvas { get; } = new();
    public double CenterHz { get; private set; }
    public double SpanHz { get; private set; }

    public Waterfall(double height)
    {
        Canvas.Height = height;
        Canvas.ClearColor = Background;
        for (int i = 0; i < blank.Length; i += 4)
        {
            blank[i] = Background.B;
            blank[i + 1] = Background.G;
            blank[i + 2] = Background.R;
            blank[i + 3] = 255;
        }
        Canvas.CreateResources += (sender, _) =>
        {
            bitmap?.Dispose();
            bitmap = CanvasBitmap.CreateFromBytes(sender, blank, Width, Height, DirectXPixelFormat.B8G8R8A8UIntNormalized);
            next = 0;
        };
        Canvas.Draw += Draw;
    }

    public void Push(Trace trace, float[] values)
    {
        if ((CenterHz != trace.CenterHz || SpanHz != trace.SampleRate) && CenterHz != 0)
            clear = true;
        CenterHz = trace.CenterHz;
        SpanHz = trace.SampleRate;
        pending = values;
        Canvas.Invalidate();
    }

    public void Clear()
    {
        pending = null;
        CenterHz = SpanHz = 0;
        clear = true;
        Canvas.Invalidate();
    }

    private void Draw(CanvasControl sender, CanvasDrawEventArgs args)
    {
        var texture = bitmap;
        if (texture == null) return;
        if (clear)
        {
            texture.SetPixelBytes(blank);
            next = 0;
            clear = false;
        }
        if (pending is { Length: > 0 } samples)
        {
            for (int x = 0; x < Width; x++)
            {
                float db = samples[x * samples.Length / Width];
                int level = (int)(Math.Clamp((float.IsFinite(db) ? db + 108 : 0) / 70, 0, 1) * 255);
                var color = Palette[level];
                int offset = x * 4;
                row[offset] = color.B;
                row[offset + 1] = color.G;
                row[offset + 2] = color.R;
                row[offset + 3] = 255;
            }
            next = (next + Height - 1) % Height;
            texture.SetPixelBytes(row, 0, next, Width, 1);
            pending = null;
        }
        double w = sender.ActualWidth, h = sender.ActualHeight;
        if (w <= 0 || h <= 0) return;
        var draw = args.DrawingSession;
        double first = h * (Height - next) / Height;
        draw.DrawImage(texture, new Rect(0, 0, w, first), new Rect(0, next, Width, Height - next), 1, CanvasImageInterpolation.NearestNeighbor);
        if (next > 0)
            draw.DrawImage(texture, new Rect(0, first, w, h - first), new Rect(0, 0, Width, next), 1, CanvasImageInterpolation.NearestNeighbor);
        var grid = Color.FromArgb(75, 135, 199, 222);
        for (int i = 1; i < 8; i++)
            draw.DrawLine((float)(i * w / 8), 0, (float)(i * w / 8), (float)h, grid);
    }

    private static readonly Color[] Palette = Enumerable.Range(0, 256).Select(index =>
    {
        static byte Component(float value) => (byte)Math.Clamp(value, 0, 255);
        float t = index / 255f;
        return Color.FromArgb(255, Component(6 + 249 * (t - 0.48f) / 0.52f),
            Component(13 + 218 * t), Component(23 + 180 * Math.Min(t * 2, 1) - 134 * Math.Max(0, (t - 0.65f) / 0.35f)));
    }).ToArray();

    public void Dispose()
    {
        Canvas.RemoveFromVisualTree();
        bitmap?.Dispose();
        bitmap = null;
    }
}

internal sealed class Spectrum
{
    public CanvasControl Canvas { get; } = new() { Height = 65, ClearColor = Color.FromArgb(255, 7, 14, 23) };
    private float[] values = [];

    public Spectrum()
    {
        Canvas.Draw += (sender, args) =>
        {
            float w = (float)sender.ActualWidth, h = (float)sender.ActualHeight;
            if (values.Length < 2 || w <= 0 || h <= 0) return;
            var drawing = args.DrawingSession;
            var grid = Color.FromArgb(85, 95, 145, 167);
            var ink = Color.FromArgb(255, 68, 217, 188);
            for (int i = 1; i < 4; i++) drawing.DrawLine(0, h * i / 4, w, h * i / 4, grid);
            float Y(float value) => h * (1 - Math.Clamp((float.IsFinite(value) ? value + 112 : 0) / 100, 0, 1));
            float step = w / (values.Length - 1);
            for (int i = 1; i < values.Length; i++)
                drawing.DrawLine((i - 1) * step, Y(values[i - 1]), i * step, Y(values[i]), ink, 1);
        };
    }

    public void Push(float[] samples)
    {
        values = samples;
        Canvas.Invalidate();
    }
}
