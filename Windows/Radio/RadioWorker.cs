using System.Buffers.Binary;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace AnaLine.Radio;

internal sealed record Trace(int Slot, double CenterHz, double SampleRate, int Bins);
internal sealed record SstvPreview(int Slot, int Width, int Height, byte[] Bgra);
internal sealed record ClipPosition(string Id, double Position, double Duration);
internal sealed record ReceiverTelemetry(string[] History, Dictionary<string, double> Measurements,
    Dictionary<string, string> Indicators, float[] Scope, string[] Events, byte[]? Raster);
internal sealed record Reply(string? Error, JsonObject? Settings, string[]? Modes,
    Trace[]? Traces, float[]? Levels, double? Milliseconds, long? AudioCursor,
    JsonObject? NewReceiver, JsonObject? NewInterferer, JsonObject[]? Antennas,
    string[]? Messages, SstvPreview[]? Images, ClipPosition[]? ClipPositions, ReceiverTelemetry[]? Telemetry);
internal sealed record Packet(Reply Reply, byte[] Pcm, float[] Spectrum);
internal sealed record PreparedSource(string Id, string Path, string Kind,
    long? StartSample = null, double? SeekOffsetSeconds = null, bool? Loop = null);

internal sealed class RadioWorker : IDisposable
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private readonly SemaphoreSlim gate = new(1);
    private readonly Process process;
    private readonly Stream input;
    private readonly Stream output;

    public RadioWorker()
    {
        var path = Path.Combine(AppContext.BaseDirectory, "Engine", "RadioWorker.exe");
        var info = new ProcessStartInfo(path)
        {
            UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true
        };
        process = Process.Start(info) ?? throw new InvalidOperationException("Radio worker could not be launched.");
        process.ErrorDataReceived += (_, args) => { if (args.Data != null) Debug.WriteLine(args.Data); };
        process.BeginErrorReadLine();
        input = process.StandardInput.BaseStream;
        output = process.StandardOutput.BaseStream;
    }

    public async Task<Packet> SendAsync(object request, CancellationToken stop = default)
    {
        await gate.WaitAsync(stop).ConfigureAwait(false);
        try
        {
            var line = Encoding.UTF8.GetBytes(JsonSerializer.Serialize(request, Json) + "\n");
            // Finish the response once a request has been sent so the next caller is aligned.
            await input.WriteAsync(line).ConfigureAwait(false);
            await input.FlushAsync().ConfigureAwait(false);
            var header = new byte[12];
            await output.ReadExactlyAsync(header).ConfigureAwait(false);
            int jsonSize = BinaryPrimitives.ReadInt32LittleEndian(header);
            int pcmSize = BinaryPrimitives.ReadInt32LittleEndian(header.AsSpan(4));
            int spectrumCount = BinaryPrimitives.ReadInt32LittleEndian(header.AsSpan(8));
            if (jsonSize is <= 0 or > 2_000_000 || pcmSize is < 0 or > 4096 ||
                spectrumCount is < 0 or > 8192)
                throw new InvalidDataException("Invalid Radio worker packet.");
            var json = new byte[jsonSize];
            var pcm = new byte[pcmSize];
            var spectrum = new float[spectrumCount];
            await output.ReadExactlyAsync(json).ConfigureAwait(false);
            await output.ReadExactlyAsync(pcm).ConfigureAwait(false);
            if (spectrumCount != 0)
            {
                var bytes = new byte[spectrumCount * sizeof(float)];
                await output.ReadExactlyAsync(bytes).ConfigureAwait(false);
                MemoryMarshal.Cast<byte, float>(bytes).CopyTo(spectrum);
            }
            var reply = JsonSerializer.Deserialize<Reply>(json, Json) ?? throw new InvalidDataException("Empty Radio response.");
            if (reply.Error != null) throw new InvalidOperationException(reply.Error);
            return new Packet(reply, pcm, spectrum);
        }
        finally { gate.Release(); }
    }

    public void Dispose()
    {
        if (!process.HasExited) process.Kill();
        process.Dispose();
    }
}
