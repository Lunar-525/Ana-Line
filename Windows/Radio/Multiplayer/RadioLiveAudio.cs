using System.Buffers.Binary;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Concentus;
using Concentus.Enums;
using NAudio.CoreAudioApi;
using NAudio.FileFormats.Mp3;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using NAudio.Dsp;

namespace AnaLine.Radio;

internal sealed class RoomAudioDecoder : IDisposable
{
    private IOpusDecoder? opus;
    private IMp3FrameDecompressor? mp3;
    private WdlResampler? resampler;
    private byte codec;
    private int channels;
    private uint? sequence;

    public (byte[] Pcm, bool Reset) Decode(LiveAudioFrame frame)
    {
        bool reset = frame.Reset || codec != frame.Codec || channels != frame.Channels ||
            (sequence.HasValue && frame.Sequence != unchecked(sequence.Value + 1));
        if (reset) Dispose();
        codec = frame.Codec;
        channels = frame.Channels;
        sequence = frame.Sequence;
        if (frame.Payload.Length == 0) return ([], reset);
        if (codec == 3)
        {
            if (frame.Payload.Length % (2 * channels) != 0) throw new InvalidDataException("Invalid PCM16 packet length.");
            return (frame.Payload, reset);
        }
        if (codec == 2)
        {
            opus ??= OpusCodecFactory.CreateDecoder(48_000, channels);
            var samples = new short[5_760 * channels];
            int read = opus.Decode(frame.Payload, samples, 5_760);
            return (MemoryMarshal.AsBytes(samples.AsSpan(0, read * channels)).ToArray(), reset);
        }
        using var data = new MemoryStream(frame.Payload, writable: false);
        using var result = new MemoryStream();
        while (data.Position < data.Length && Mp3Frame.LoadFromStream(data) is { } mp3Frame)
        {
            if ((mp3Frame.ChannelMode == ChannelMode.Mono ? 1 : 2) != channels)
                throw new InvalidDataException("MP3 channel flag differs from the audio frame.");
            mp3 ??= new DmoMp3FrameDecompressor(new Mp3WaveFormat(mp3Frame.SampleRate, channels,
                mp3Frame.FrameLength, mp3Frame.BitRate));
            var bytes = new byte[16_384];
            int length = mp3.DecompressFrame(mp3Frame, bytes, 0);
            if (length == 0) continue;
            if (mp3.OutputFormat.SampleRate == 48_000) { result.Write(bytes, 0, length); continue; }
            if (resampler == null)
            {
                resampler = new WdlResampler();
                resampler.SetFeedMode(true);
                resampler.SetRates(mp3.OutputFormat.SampleRate, 48_000);
            }
            int frames = length / (channels * 2);
            resampler.ResamplePrepare(frames, channels, out var input, out int index);
            for (int i = 0; i < frames * channels; i++)
                input[index + i] = BinaryPrimitives.ReadInt16LittleEndian(bytes.AsSpan(i * 2)) / 32768f;
            var samples = new float[((int)Math.Ceiling(frames * 48_000.0 / mp3.OutputFormat.SampleRate) + 32) * channels];
            int count = resampler.ResampleOut(samples, 0, frames, samples.Length / channels, channels);
            result.Write(ToPcm(samples.AsSpan(0, count * channels)));
        }
        if (result.Length > 65_536) throw new InvalidDataException("MP3 packet exceeds the decoded audio limit.");
        return (result.ToArray(), reset);
    }

    public static byte[] ToPcm(ReadOnlySpan<float> data)
    {
        var output = new byte[data.Length * 2];
        for (int i = 0; i < data.Length; i++)
            BinaryPrimitives.WriteInt16LittleEndian(output.AsSpan(i * 2), (short)(Math.Clamp(data[i], -1, 1) * 32767));
        return output;
    }

    public void Dispose()
    {
        opus?.Dispose(); opus = null;
        mp3?.Dispose(); mp3 = null;
        resampler = null;
        sequence = null;
    }
}

internal static class RoomAudioSender
{
    public static async Task Mp3Async(string path, Func<byte[], int, int, Task> send, CancellationToken stop)
    {
        await using var file = File.OpenRead(path);
        var clock = Stopwatch.StartNew();
        double deadline = 0;
        long position = 0;
        while (!stop.IsCancellationRequested && Mp3Frame.LoadFromStream(file) is { } mp3)
        {
            var wait = deadline - clock.Elapsed.TotalMilliseconds;
            if (wait > 0) await Task.Delay(TimeSpan.FromMilliseconds(wait), stop);
            int channels = mp3.ChannelMode == ChannelMode.Mono ? 1 : 2;
            deadline += mp3.SampleCount * 1000.0 / mp3.SampleRate;
            long next = (long)Math.Round(deadline * 48);
            int frames = (int)(next - position);
            position = next;
            await send(mp3.RawData, channels, frames);
        }
    }

    public static async Task CaptureAsync(bool loopback, bool opus, Func<byte[], int, int, Task> send, CancellationToken stop)
    {
        using WasapiCapture capture = loopback ? new WasapiLoopbackCapture() : new WasapiCapture();
        var fifo = new BufferedWaveProvider(capture.WaveFormat)
        {
            BufferDuration = TimeSpan.FromMilliseconds(250), DiscardOnBufferOverflow = true, ReadFully = true
        };
        capture.DataAvailable += (_, args) => fifo.AddSamples(args.Buffer, 0, args.BytesRecorded);
        var stopped = new TaskCompletionSource<Exception?>(TaskCreationOptions.RunContinuationsAsynchronously);
        capture.RecordingStopped += (_, args) => stopped.TrySetResult(args.Exception);
        var samples = fifo.ToSampleProvider();
        if (samples.WaveFormat.Channels == 1) samples = new MonoToStereoSampleProvider(samples);
        if (samples.WaveFormat.Channels > 2)
        {
            var stereo = new MultiplexingSampleProvider([samples], 2);
            stereo.ConnectInputToOutput(0, 0);
            stereo.ConnectInputToOutput(1, 1);
            samples = stereo;
        }
        if (capture.WaveFormat.SampleRate != 48_000) samples = new WdlResamplingSampleProvider(samples, 48_000);
        int channels = samples.WaveFormat.Channels;
        using var encoder = opus ? OpusCodecFactory.CreateEncoder(48_000, channels, OpusApplication.OPUS_APPLICATION_AUDIO) : null;
        const int frames = 960;
        var block = new float[frames * channels];
        var encoded = new byte[4_000];
        capture.StartRecording();
        try
        {
            using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(20));
            while (await timer.WaitForNextTickAsync(stop))
            {
                if (stopped.Task.IsCompleted) throw (await stopped.Task) ?? new IOException("Audio capture stopped.");
                samples.Read(block, 0, block.Length);
                byte[] packet = encoder == null ? RoomAudioDecoder.ToPcm(block)
                    : encoded.AsSpan(0, encoder.Encode(block, frames, encoded, encoded.Length)).ToArray();
                await send(packet, channels, frames);
            }
        }
        finally { capture.StopRecording(); }
    }
}
