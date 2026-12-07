using System.Buffers.Binary;
using NAudio.Wave;

namespace AnaLine.Radio;

internal sealed class RadioAudio(RadioWorker worker)
{
    private readonly WaveFormat format = new(48_000, 16, 2);
    private CancellationTokenSource? cancellation;
    private Task? producer;
    private WaveOutEvent? output;
    private volatile float gain = 0.5f;

    public Packet? Latest;
    public bool IsPlaying => producer != null;
    public long UnderrunFrames => reader?.UnderrunFrames ?? 0;
    public Exception? Failure { get; private set; }
    private Fifo? reader;

    public void SetGain(float level, bool muted) => gain = muted ? 0 : level;

    public void Start()
    {
        if (producer != null) return;
        Failure = null;
        var buffer = new BufferedWaveProvider(format) { BufferDuration = TimeSpan.FromMilliseconds(200), ReadFully = false };
        var fifo = new Fifo(buffer);
        var device = new WaveOutEvent { DeviceNumber = -1, DesiredLatency = 80, NumberOfBuffers = 3 };
        try { device.Init(fifo); }
        catch { device.Dispose(); throw; }
        device.PlaybackStopped += (_, args) => { if (args.Exception != null) Failure = args.Exception; };
        reader = fifo;
        output = device;
        var source = new CancellationTokenSource();
        cancellation = source;
        producer = Task.Run(() => ProduceAsync(device, buffer, source.Token));
    }

    private async Task ProduceAsync(WaveOutEvent device, BufferedWaveProvider buffer, CancellationToken stop)
    {
        try
        {
            bool started = false;
            int block = 0;
            while (!stop.IsCancellationRequested)
            {
                if (buffer.BufferedDuration.TotalMilliseconds > 85)
                {
                    await Task.Delay(3, stop).ConfigureAwait(false);
                    continue;
                }
                var packet = await worker.SendAsync(new { operation = "render", measure = block++ % 4 == 0 }, stop).ConfigureAwait(false);
                if (stop.IsCancellationRequested) break;
                if (packet.Pcm.Length != 4096) throw new InvalidDataException("Unexpected Radio audio block size.");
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
        }
        catch (OperationCanceledException) when (stop.IsCancellationRequested) { }
        catch (Exception error) { Failure = error; }
    }

    private static void ApplyGain(byte[] pcm, float level)
    {
        for (int offset = 0; offset < pcm.Length; offset += 2)
        {
            var sample = pcm.AsSpan(offset, 2);
            BinaryPrimitives.WriteInt16LittleEndian(sample, (short)(BinaryPrimitives.ReadInt16LittleEndian(sample) * level));
        }
    }

    public async Task StopAsync()
    {
        var current = producer;
        if (current == null) return;
        cancellation!.Cancel();
        await current;
        output!.Dispose();
        cancellation.Dispose();
        output = null;
        cancellation = null;
        producer = null;
    }

    private sealed class Fifo(BufferedWaveProvider buffer) : IWaveProvider
    {
        private long underrun;
        public WaveFormat WaveFormat => buffer.WaveFormat;
        public long UnderrunFrames => Interlocked.Read(ref underrun);

        public int Read(byte[] destination, int offset, int count)
        {
            int read = buffer.Read(destination, offset, count);
            if (read < count)
            {
                Array.Clear(destination, offset + read, count - read);
                Interlocked.Add(ref underrun, (count - read) / WaveFormat.BlockAlign);
            }
            return count;
        }
    }
}
