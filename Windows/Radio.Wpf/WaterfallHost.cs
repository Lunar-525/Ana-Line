using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows.Interop;

namespace AnaLine.Radio;

internal sealed class WaterfallHost : HwndHost
{
    [StructLayout(LayoutKind.Sequential)]
    internal readonly record struct Marker(double Frequency, uint Color, int Label);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void Tune(double frequency);

    private readonly Tune tune;
    private readonly int slot;
    public event Action<double>? FrequencyPicked;
    public string Renderer { get; private set; } = "Direct2D starting";
    public bool Displayed { get; private set; }

    public WaterfallHost(int slot)
    {
        this.slot = slot;
        tune = frequency => FrequencyPicked?.Invoke(frequency);
    }

    protected override HandleRef BuildWindowCore(HandleRef parent)
    {
        nint child = RadioPlotCreate(parent.Handle, tune, slot);
        if (child == 0) throw new Win32Exception(Marshal.GetLastWin32Error(), "Could not create the waterfall window.");
        return new HandleRef(this, child);
    }

    protected override void DestroyWindowCore(HandleRef child) => DestroyWindow(child.Handle);

    public unsafe void Push(Trace trace, ReadOnlySpan<float> values, float level)
    {
        if (Handle == 0 || values.IsEmpty) return;
        fixed (float* data = values)
            RadioPlotPush(Handle, data, values.Length, trace.CenterHz, trace.SampleRate, level);
    }

    public void Viewport(double zoom, double pan)
    {
        if (Handle == 0) return;
        RadioPlotViewport(Handle, zoom, pan);
        Present();
    }

    public unsafe void Markers(ReadOnlySpan<Marker> markers)
    {
        if (Handle == 0) return;
        fixed (Marker* data = markers)
            RadioPlotMarkers(Handle, data, markers.Length);
    }

    public void Present()
    {
        int result = Handle == 0 ? 0 : RadioPlotPresent(Handle);
        Displayed = result is 1 or 2;
        Renderer = result switch
        {
            1 => "Direct2D GPU", 2 => "Direct2D software", 3 => "Direct2D occluded", _ => "Direct2D reconnecting"
        };
    }

    public void Clear()
    {
        if (Handle != 0) RadioPlotClear(Handle);
    }

    [DllImport("RadioWaterfalls.dll", CallingConvention = CallingConvention.Cdecl, SetLastError = true)]
    private static extern nint RadioPlotCreate(nint parent, Tune callback, int slot);

    [DllImport("RadioWaterfalls.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern unsafe void RadioPlotPush(nint hwnd, float* values, int count,
        double center, double rate, float level);

    [DllImport("RadioWaterfalls.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern void RadioPlotViewport(nint hwnd, double zoom, double pan);

    [DllImport("RadioWaterfalls.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern unsafe void RadioPlotMarkers(nint hwnd, Marker* markers, int count);

    [DllImport("RadioWaterfalls.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int RadioPlotPresent(nint hwnd);

    [DllImport("RadioWaterfalls.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern void RadioPlotClear(nint hwnd);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyWindow(nint hwnd);
}
