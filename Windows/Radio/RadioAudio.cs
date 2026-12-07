using System.Buffers.Binary;
using System.Runtime.InteropServices;
using System.Threading.Channels;
using NAudio;
using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace AnaLine.Radio;

internal sealed record RadioOutputDevice(int Index, string Name);

internal sealed class RadioAudio(RadioWorker worker)
{
    private static readonly WaveFormat Format = new(48_000, 16, 2);
    private CancellationTokenSource? cancellation;
    private Task? producer;
    private volatile float gain = 0.5f;
    private volatile RadioOutputDevice? preferred;
    private MonitorRecording? recording;
    private long underrunFrames;
    private volatile string outputStatus = "System default";
    private volatile Exception? failure;

    public Packet? Latest;
    public bool IsPlaying => producer != null;
    public long UnderrunFrames => Interlocked.Read(ref underrunFrames);
    public Exception? Failure => failure;
    public string OutputStatus => outputStatus;
    public RadioOutputDevice? Selected => preferred;
    public bool IsRecording => Volatile.Read(ref recording) != null;
    public Exception? RecordingError => Volatile.Read(ref recording)?.Error;

    public static RadioOutputDevice[] Devices()
    {
        var devices = new List<RadioOutputDevice>();
        for (int i = 0; i < WaveOut.DeviceCount; i++)
        {
            try { devices.Add(new(i, WaveOut.GetCapabilities(i).ProductName)); }
            catch (MmException) { } // Device was removed during enumeration.
        }
        return devices.ToArray();
    }

    public void SelectDevice(RadioOutputDevice? device) => preferred = device;
    public void SetGain(float level, bool muted) => gain = muted ? 0 : level;

    public void Start()
    {
        if (producer != null) return;
        failure = null;
        Interlocked.Exchange(ref underrunFrames, 0);
        var source = new CancellationTokenSource();
        cancellation = source;
        producer = Task.Run(() => ProduceAsync(source.Token));
    }

    public void StartRecording(string path)
    {
        if (IsRecording) throw new InvalidOperationException("A recording is already active.");
        Volatile.Write(ref recording, new MonitorRecording(path, Format));
    }

    public async Task<double> StopRecordingAsync()
    {
        var current = Interlocked.Exchange(ref recording, null);
        return current == null ? 0 : await current.CompleteAsync();
    }

    private async Task ProduceAsync(CancellationToken stop)
    {
        int block = 0;
        RadioOutputDevice? fallbackFor = null;
        long retryPreferredAt = 0;
        try
        {
            while (!stop.IsCancellationRequested)
            {
                var selected = preferred;
                var devices = Devices();
                var match = devices.FirstOrDefault(device => device == selected)
                    ?? devices.FirstOrDefault(device => device.Name == selected?.Name);
                bool retryWithDefault = selected != null && selected == fallbackFor && Environment.TickCount64 < retryPreferredAt;
                int number = retryWithDefault ? -1 : match?.Index ?? -1;
                string? defaultEndpoint = number == -1 ? DefaultEndpoint() : null;
                outputStatus = number != -1 ? match!.Name : selected == null ? "System default" : "Device unavailable · system default";
                var buffer = new BufferedWaveProvider(Format) { BufferDuration = TimeSpan.FromMilliseconds(200), ReadFully = false };
                using var device = new WaveOutEvent { DeviceNumber = number, DesiredLatency = 80, NumberOfBuffers = 3 };
                var stopped = new TaskCompletionSource<Exception?>(TaskCreationOptions.RunContinuationsAsynchronously);
                device.PlaybackStopped += (_, args) => stopped.TrySetResult(args.Exception);
                try
                {
                    device.Init(new Fifo(buffer, frames => Interlocked.Add(ref underrunFrames, frames)));
                    bool started = false;
                    var startedAt = System.Diagnostics.Stopwatch.StartNew();
                    while (!stop.IsCancellationRequested && selected == preferred && !stopped.Task.IsCompleted)
                    {
                        // Poll periodically because some WaveOut drivers never signal removal.
                        if (startedAt.ElapsedMilliseconds >= 1500)
                        {
                            startedAt.Restart();
                            var available = Devices();
                            if (number != -1 && !available.Any(item => item.Index == number && item.Name == match!.Name)) break;
                            if (number == -1 && defaultEndpoint != DefaultEndpoint()) break;
                            if (number == -1 && selected != null && (selected != fallbackFor || Environment.TickCount64 >= retryPreferredAt) &&
                                available.Any(item => item.Name == selected.Name)) break;
                        }
                        if (buffer.BufferedDuration.TotalMilliseconds > 85)
                        {
                            await Task.Delay(3, stop).ConfigureAwait(false);
                            continue;
                        }
                        var packet = await worker.SendAsync(new { operation = "render", measure = block++ % 4 == 0 }, stop).ConfigureAwait(false);
                        if (stop.IsCancellationRequested) break;
                        if (packet.Pcm.Length != 4096) throw new InvalidDataException("Unexpected Radio audio block size.");
                        Volatile.Read(ref recording)?.Append(packet.Pcm);
                        ApplyGain(packet.Pcm, gain);
                        buffer.AddSamples(packet.Pcm, 0, packet.Pcm.Length);
                        if (packet.Reply.Traces != null && packet.Reply.Levels != null)
                            Interlocked.Exchange(ref Latest, packet);
                        if (!started && buffer.BufferedDuration.TotalMilliseconds >= 80)
                        {
                            device.Play();
                            started = true;
                        }
                    }
                    if (stopped.Task.IsCompleted && selected == preferred && !stop.IsCancellationRequested)
                    {
                        await ReconnectAsync(selected, number, stop).ConfigureAwait(false);
                    }
                }
                catch (MmException)
                {
                    await ReconnectAsync(selected, number, stop).ConfigureAwait(false);
                }
            }
        }
        catch (OperationCanceledException) when (stop.IsCancellationRequested) { }
        catch (Exception error) { failure = error; }

        Task ReconnectAsync(RadioOutputDevice? selected, int deviceNumber, CancellationToken token)
        {
            outputStatus = "WaveOut reconnecting";
            fallbackFor = deviceNumber == -1 ? null : selected;
            retryPreferredAt = deviceNumber == -1 ? 0 : Environment.TickCount64 + 10_000;
            return Task.Delay(400, token);
        }

        static void ApplyGain(byte[] pcm, float level)
        {
            for (int offset = 0; offset < pcm.Length; offset += 2)
            {
                var sample = pcm.AsSpan(offset, 2);
                BinaryPrimitives.WriteInt16LittleEndian(sample, (short)(BinaryPrimitives.ReadInt16LittleEndian(sample) * level));
            }
        }
    }

    private static string? DefaultEndpoint()
    {
        try
        {
            using var enumerator = new MMDeviceEnumerator();
            using var endpoint = enumerator.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia);
            return endpoint.ID;
        }
        catch (COMException) { return null; }
    }

    public async Task StopAsync()
    {
        var current = producer;
        if (current == null) return;
        cancellation!.Cancel();
        await current;
        cancellation.Dispose();
        cancellation = null;
        producer = null;
    }

    private sealed class Fifo(BufferedWaveProvider buffer, Action<int> missingFrames) : IWaveProvider
    {
        public WaveFormat WaveFormat => buffer.WaveFormat;
        public int Read(byte[] destination, int offset, int count)
        {
            int read = buffer.Read(destination, offset, count);
            if (read < count)
            {
                Array.Clear(destination, offset + read, count - read);
                missingFrames((count - read) / WaveFormat.BlockAlign);
            }
            return count;
        }
    }
}

internal sealed class MonitorRecording
{
    private readonly Channel<byte[]> queue = Channel.CreateBounded<byte[]>(128);
    private readonly Task<double> writer;
    private volatile Exception? error;
    private int closing;

    public Exception? Error => error;

    public MonitorRecording(string destination, WaveFormat format)
    {
        var temporary = destination + "." + Guid.NewGuid().ToString("N") + ".tmp";
        writer = Task.Run(async () =>
        {
            long bytes = 0;
            try
            {
                using (var wave = new WaveFileWriter(temporary, format))
                    await foreach (var block in queue.Reader.ReadAllAsync())
                    {
                        if (bytes + block.Length > uint.MaxValue - 64)
                            throw new IOException("The WAV recording has reached the RIFF size limit.");
                        wave.Write(block, 0, block.Length);
                        bytes += block.Length;
                    }
                File.Move(temporary, destination, true);
                return (double)bytes / format.AverageBytesPerSecond;
            }
            catch (Exception failure)
            {
                error = failure;
                queue.Writer.TryComplete(failure);
                throw;
            }
            finally { File.Delete(temporary); }
        });
    }

    public void Append(byte[] block)
    {
        if (Volatile.Read(ref closing) != 0 || error != null) return;
        if (!queue.Writer.TryWrite((byte[])block.Clone()) && Volatile.Read(ref closing) == 0)
        {
            error = new IOException("The disk could not keep up with WAV recording.");
            queue.Writer.TryComplete(error);
        }
    }

    public Task<double> CompleteAsync()
    {
        Interlocked.Exchange(ref closing, 1);
        queue.Writer.TryComplete();
        return writer;
    }
}
