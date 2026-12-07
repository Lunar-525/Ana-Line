using System.Collections.Concurrent;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;

namespace AnaLine.Radio;

internal sealed partial class RadioDesk
{
    private readonly Dictionary<Guid, RoomAudioDecoder> liveDecoders = [];
    private long receivedLiveBlocks;
    private readonly ConcurrentQueue<LiveAudioFrame> localFrames = new();
    private CancellationTokenSource? liveStop;
    private Task? liveSending;
    private string? liveTx;
    private bool liveWasEnabled;

    private void ShowLivePanel(string id)
    {
        if (room == null || !CanEditTx(id)) return;
        var content = new StackPanel { Margin = new Thickness(8) };
        if (liveStop != null) content.Children.Add(Button("Stop live transmission", StopLiveAsync));
        else
        {
            content.Children.Add(Button("Stream MP3 file…", async () =>
            {
                var picker = new OpenFileDialog { Filter = "MP3 audio (*.mp3)|*.mp3" };
                if (picker.ShowDialog(DialogOwner) == true) await StartLiveAsync(id, 1, false, picker.FileName);
            }));
            content.Children.Add(Button("Start microphone · Opus", () => StartLiveAsync(id, 2, false)));
            content.Children.Add(Button("Start loopback · Opus", () => StartLiveAsync(id, 2, true)));
            content.Children.Add(Button("Start microphone · PCM16", () => StartLiveAsync(id, 3, false)));
        }
        ShowPanel("TX · Live audio", content, 315);
    }

    private async Task StartLiveAsync(string id, byte codec, bool loopback, string? file = null)
    {
        var active = room;
        var tx = ownedTransmitters.FirstOrDefault(x => Same(Id(x), id));
        if (active == null || tx == null || !AudioMode(Mp.Str(tx, "mode")) || liveStop != null) return;
        if (file == null && codec == 1) throw new InvalidDataException("Choose an MP3 file first.");
        // Configure before sending any packet. The channel flag in each packet
        // reflects the actual capture or MP3 format.
        var live = new JsonObject
        {
            ["kind"] = "live_audio", ["codec"] = codec == 1 ? "mp3" : codec == 2 ? "opus" : "pcm16",
            ["sampleRate"] = 48_000, ["channels"] = 2, ["startSample"] = active.Sample,
            ["revision"] = Mp.Int(published.GetValueOrDefault(id)?["source"], "revision") + 1
        };
        if (file != null)
        {
            using var source = File.OpenRead(file);
            var first = NAudio.Wave.Mp3Frame.LoadFromStream(source) ?? throw new InvalidDataException("The file contains no MP3 frames.");
            live["sampleRate"] = first.SampleRate;
            live["channels"] = first.ChannelMode == NAudio.Wave.ChannelMode.Mono ? 1 : 2;
            live["bitrateKbps"] = first.BitRate / 1000;
        }
        roomLive[id] = live;
        liveWasEnabled = Mp.On(tx, "enabled");
        tx["enabled"] = true;
        try
        {
            await PublishRoomAsync(active);
            await ConfigureAsync(session!, prepared.Values, false);
        }
        catch { roomLive.Remove(id); tx["enabled"] = liveWasEnabled; throw; }
        var capture = liveStop = new CancellationTokenSource();
        liveTx = id;
        Guid txId = Guid.Parse(id);
        long sample = active.Sample;
        uint seq = 0;
        int lastChannels = 2;
        liveSending = Task.Run(async () =>
        {
            try
            {
                if (file == null) await RoomAudioSender.CaptureAsync(loopback, codec == 2, Send, capture.Token);
                else await RoomAudioSender.Mp3Async(file, Send, capture.Token);
            }
            catch (OperationCanceledException) when (capture.IsCancellationRequested) { }
            catch (Exception error) { await Dispatcher.InvokeAsync(() => message = error.Message); }
            finally
            {
                try
                {
                    var end = new LiveAudioFrame(txId, codec, (byte)(4 | (lastChannels - 1)), seq, sample, []);
                    EnqueueLocal(end);
                    await active.SendAudioAsync(end);
                }
                catch (Exception error) { System.Diagnostics.Debug.WriteLine(error); }
            }
        });
        message = "Live transmission started";
        ShowLivePanel(id);

        async Task Send(byte[] data, int channels, int frames)
        {
            byte flags = (byte)((channels - 1) | (seq == 0 ? 2 : 0));
            var frame = new LiveAudioFrame(txId, codec, flags, seq++, sample, data);
            sample += frames;
            lastChannels = channels;
            EnqueueLocal(frame);
            await active.SendAudioAsync(frame);
        }
    }

    private void EnqueueLocal(LiveAudioFrame frame)
    {
        while (localFrames.Count >= 16) localFrames.TryDequeue(out _);
        localFrames.Enqueue(frame);
    }

    private async Task StopLiveAsync()
    {
        var handle = liveStop;
        if (handle == null) return;
        handle.Cancel();
        if (liveSending != null) await liveSending;
        if (liveTx != null)
        {
            roomLive.Remove(liveTx);
            if (!liveWasEnabled && ownedTransmitters.FirstOrDefault(tx => Same(Id(tx), liveTx)) is { } tx)
            {
                tx["enabled"] = false;
                UpdateMixer();
            }
        }
        liveTx = null; liveStop = null; liveSending = null;
        handle.Dispose();
        roomSceneChanged = true;
        scenePanel?.Close();
    }

    private async Task ReceiveLiveAsync(RadioMultiplayerClient active)
    {
        var ids = Items(session!.Transmitters).Where(tx => AudioMode(Mp.Str(tx, "mode"))).Select(Id)
            .Where(id => roomLive.ContainsKey(id) ||
                Mp.Str(roomTransmitters.GetValueOrDefault(id)?["source"], "kind") == "live_audio")
            .Select(Guid.Parse).ToHashSet();
        foreach (var tx in liveDecoders.Keys.Where(tx => !ids.Contains(tx)).ToArray())
        {
            liveDecoders[tx].Dispose();
            liveDecoders.Remove(tx);
        }
        for (int i = 0; i < 64; i++)
        {
            if (!localFrames.TryDequeue(out var audioFrame) && !active.TryAudio(out audioFrame)) break;
            if (room != active || audioFrame == null || !ids.Contains(audioFrame.Tx)) continue;
            if (!audio!.IsPlaying && !audioFrame.End) continue;
            long lag = active.Sample - audioFrame.Sample;
            if (lag is > 48_000 or < -48_000 || (audioFrame.Payload.Length == 0 && !audioFrame.End)) continue;
            string id = audioFrame.Tx.ToString();
            if (!liveDecoders.TryGetValue(audioFrame.Tx, out var decoder))
                liveDecoders[audioFrame.Tx] = decoder = new RoomAudioDecoder();
            try
            {
                var (pcm, reset) = decoder.Decode(audioFrame);
                if (audioFrame.End)
                {
                    // A short silent tail lets the worker drain its jitter reserve.
                    pcm = new byte[4_096 * audioFrame.Channels * 2];
                    decoder.Dispose();
                    liveDecoders.Remove(audioFrame.Tx);
                }
                await worker!.SendAsync(new { operation = "pushStreamAudio", sourceID = id, channels = audioFrame.Channels,
                    reset, pcm16Base64 = pcm });
                if (!audioFrame.End && pcm.Length > 0) receivedLiveBlocks++;
            }
            catch (Exception error) when (room == active)
            {
                System.Diagnostics.Debug.WriteLine(error);
                message = "Live audio · " + error.Message;
            }
        }
        if (liveSending?.IsCompleted == true) await StopLiveAsync();
    }
}
