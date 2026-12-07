using System.ComponentModel;
using System.Diagnostics;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;

namespace AnaLine.Radio;

internal sealed partial class RadioDesk
{
    private readonly MediaCache mediaCache = new();
    private readonly Dictionary<string, MediaReference> references = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, PreparedSource> prepared = new(StringComparer.OrdinalIgnoreCase);
    private RadioWorker? worker;
    private RadioAudio? audio;
    private RadioSession? session;
    private string[] modes = [];
    private JsonObject? receiverTemplate, jammerTemplate;
    private JsonObject[] antennaTemplates = [];
    private string? message;
    private bool dirty, busy, editPending, applying, closing, closeReady;
    private double renderMilliseconds;
    private List<double>? renderMeasurements;

    private async Task InitializeAsync()
    {
        worker = new RadioWorker();
        var hello = (await worker.SendAsync(new { operation = "hello", preserveReceiverCount = true })).Reply;
        modes = hello.Modes ?? [];
        receiverTemplate = hello.NewReceiver;
        jammerTemplate = hello.NewInterferer;
        antennaTemplates = hello.Antennas ?? [];
        session = new RadioSession(hello.Settings ?? throw new InvalidDataException("Radio worker returned no default scene."));
        audio = new RadioAudio(worker);
        audio.SetGain(session.Volume, session.Muted);
        if (!string.IsNullOrWhiteSpace(initialSession)) await LoadAsync(initialSession);
        else
        {
            BuildScene();
            await PreviewAsync();
        }
        ResetHistory();
        refresh.Start();
    }

    private void Refresh()
    {
        if (audio == null) return;
        if (status.Text.StartsWith("Online ·", StringComparison.Ordinal) && status.Text.IndexOf("   |   ", StringComparison.Ordinal) is var divider && divider >= 0)
            status.Text = status.Text[(divider + 7)..];
        var packet = Interlocked.Exchange(ref audio.Latest, null);
        RefreshAudioControls();
        if (packet != null)
        {
            Render(packet);
            if (wideband?.Displayed == true) renderMeasurements?.Add(renderMilliseconds);
            var time = TimeSpan.FromSeconds((packet.Reply.AudioCursor ?? 0) / 48_000.0);
            status.Text = $"WaveOut   |   {RendererStatus}   |   {time:hh\\:mm\\:ss}   |   DSP {packet.Reply.Milliseconds:F1} ms   |   Draw {renderMilliseconds:F1} ms   |   Underrun {audio.UnderrunFrames:N0} frames";
        }
        if (audio.Failure != null) status.Text = audio.Failure.Message;
        else if (!audio.IsPlaying)
            status.Text = $"{RendererStatus}   |   {message ?? "Local scene · WaveOut"}";
        if (room != null) status.Text = RoomStatus() + "   |   " + status.Text;
    }

    private string RendererStatus
        => wideband?.Renderer == "Direct2D GPU" && rxPlots.Any(plot => plot?.Renderer == "Direct2D software")
            ? "Direct2D mixed" : wideband?.Renderer ?? "Direct2D starting";

    private void Render(Packet packet)
    {
        var start = Stopwatch.GetTimestamp();
        int offset = 0;
        uint visible = 0;
        foreach (var trace in packet.Reply.Traces ?? [])
        {
            if (trace.Bins <= 0 || trace.Bins > packet.Spectrum.Length - offset) break;
            var samples = packet.Spectrum.AsSpan(offset, trace.Bins);
            offset += trace.Bins;
            if (trace.Slot is >= 0 and < 16)
            {
                txSpectra[trace.Slot]?.Push(samples);
                visible |= 1u << trace.Slot;
            }
            else if (trace.Slot is >= 16 and <= 20)
            {
                var levels = packet.Reply.Levels;
                int rx = trace.Slot - 16;
                float level = levels != null && rx < levels.Length ? levels[rx] : -120;
                if (rx == 4) wideband?.Push(trace, samples, level);
                else rxPlots[rx]?.Push(trace, samples, level);
            }
            else if (trace.Slot is >= 32 and < 36) waveforms[trace.Slot - 32]?.Push(samples);
        }
        for (int i = 0; i < txSpectra.Length; i++)
            if ((visible & (1u << i)) == 0) txSpectra[i]?.Push([]);
        if (packet.Reply.Levels is { } measured)
        {
            for (int i = 0; i < Math.Min(4, measured.Length); i++)
            {
                if (rxTelemetry[i] is { } field) field.Text = $"RF {measured[i]:+0;-0;0} dB";
                if (rxMeters[i] is { } meter) meter.Value = Math.Clamp(measured[i], -90, 0);
            }
        }
        if (packet.Reply.Messages is { } messages)
            for (int i = 0; i < Math.Min(4, messages.Length); i++)
                if (messageViews[i] is { } display && !string.IsNullOrEmpty(messages[i])) display.Text = messages[i];
        ApplyTelemetry(packet.Reply);
        foreach (var image in packet.Reply.Images ?? [])
            if (image.Slot is >= 0 and < 4 && sstvViews[image.Slot] is { } display &&
                image.Width is > 0 and <= 160 && image.Height is > 0 and <= 240 &&
                image.Bgra.Length == image.Width * image.Height * 4)
            {
                var bitmap = BitmapSource.Create(image.Width, image.Height, 96, 96, PixelFormats.Bgra32, null,
                    image.Bgra, image.Width * 4);
                bitmap.Freeze();
                display.Source = bitmap;
            }
        foreach (var plot in rxPlots) plot?.Present();
        wideband?.Present();
        renderMilliseconds = Stopwatch.GetElapsedTime(start).TotalMilliseconds;
    }

    private void Changed()
    {
        if (room == null) CaptureEdit();
        UpdateTitle();
        map.InvalidateVisual();
        UpdateMixerIndicators();
        UpdatePlotMarkers();
        QueueEdit();
    }

    private void QueueEdit()
    {
        editPending = true;
        editTimer.Stop();
        editTimer.Start();
    }

    private void ChangeGain()
    {
        audio!.SetGain(session!.Volume, session.Muted);
        if (room == null) CaptureEdit();
        UpdateTitle();
    }

    private void UpdateTitle()
    {
        var name = session?.FilePath is { } path ? Path.GetFileNameWithoutExtension(path) : "Radio";
        title.Text = dirty ? name + " *" : name;
        Title = $"AnaLine · Radio WPF — {title.Text}";
    }

    private async Task ApplyEditsAsync()
    {
        if (applying || busy || !editPending || session == null) return;
        applying = true;
        editPending = false;
        try
        {
            await ConfigureAsync(session, prepared.Values, false);
            if (audio?.IsPlaying != true) await PreviewAsync();
        }
        finally
        {
            applying = false;
            if (editPending) editTimer.Start();
        }
    }

    private Task<Packet> ConfigureAsync(RadioSession current, IEnumerable<PreparedSource> sources, bool reset)
        => worker!.SendAsync(new
        {
            operation = "configure", settings = current.Settings.DeepClone(), monitor = current.Monitor.DeepClone(),
            sources = RoomSources(sources).ToArray(), environmentRX = current.Environment,
            soloedTX = room == null ? current.Soloed : [], reset,
            preserveReceiverCount = true, zoomedRX = rxZoom, freePanorama
        });

    private async Task PreviewAsync()
    {
        var packet = await worker!.SendAsync(new { operation = "render", measure = true });
        if (!closing) Render(packet);
    }

    private async Task TogglePlaybackAsync()
    {
        if (audio == null || session == null) return;
        if (audio.IsPlaying)
        {
            await audio.StopAsync();
            play.Content = "Play";
            message = $"Paused   |   Underrun {audio.UnderrunFrames:N0} frames";
        }
        else
        {
            if (room is { } active) await worker!.SendAsync(new { operation = "syncClock", serverSample = active.Sample });
            await ConfigureAsync(session, prepared.Values, false);
            editPending = false;
            audio.Start();
            play.Content = "Pause";
        }
    }

    private Button SessionMenu()
    {
        var menu = ActionMenu("Session  ⌄",
        [
            ("Open Session…", () => _ = RunAsync(OpenAsync)),
            ("Save Session", () => _ = RunAsync(SaveCurrentAsync)),
            ("Save Session As…", () => _ = RunAsync(SaveAsync))
        ]);
        var open = new System.Windows.Input.RoutedCommand();
        var save = new System.Windows.Input.RoutedCommand();
        InputBindings.Add(new System.Windows.Input.KeyBinding(open, System.Windows.Input.Key.O, System.Windows.Input.ModifierKeys.Control));
        InputBindings.Add(new System.Windows.Input.KeyBinding(save, System.Windows.Input.Key.S, System.Windows.Input.ModifierKeys.Control));
        CommandBindings.Add(new System.Windows.Input.CommandBinding(open, async (_, _) => await RunAsync(OpenAsync)));
        CommandBindings.Add(new System.Windows.Input.CommandBinding(save, async (_, _) => await RunAsync(SaveCurrentAsync)));
        return menu;
    }

    private async Task SaveCurrentAsync()
    {
        if (room != null) { message = "Disconnect to save the local session."; return; }
        if (session?.FilePath is not { } path) { await SaveAsync(); return; }
        await session.SaveAsync(path, references.Values);
        dirty = false;
        lastEdit = cleanEdit = CaptureState();
        message = "Saved " + Path.GetFileName(path);
        UpdateTitle();
    }

    private async Task ResetTimeAsync()
    {
        if (room != null) { message = "The room clock is managed by the server."; return; }
        if (session == null || audio == null) return;
        bool playing = audio.IsPlaying;
        if (playing) await TogglePlaybackAsync();
        await ConfigureAsync(session, prepared.Values, true);
        foreach (var plot in rxPlots) plot?.Clear();
        wideband?.Clear();
        Interlocked.Exchange(ref audio.Latest, null);
        if (playing) await TogglePlaybackAsync();
        else await PreviewAsync();
        message = "Simulation time reset";
    }

    private async Task ChangeReceiverCountAsync(bool append)
    {
        var current = session!;
        var receivers = current.Receivers;
        if (append)
        {
            if (receivers.Count >= 4 || receiverTemplate == null) return;
            var newReceiver = receiverTemplate.DeepClone().AsObject();
            newReceiver["id"] = Guid.NewGuid().ToString();
            newReceiver["tuningHz"] = current.Transmitters.FirstOrDefault(tx => tx!["enabled"]!.GetValue<bool>())?
                ["carrierHz"]?.GetValue<double>() ?? 100e6;
            receivers.Add(newReceiver);
            if (receivers.Count == 1) freePanorama = false;
        }
        else
        {
            if (receivers.Count <= 1) return;
            var id = Id(receivers[^1]!);
            receivers.RemoveAt(receivers.Count - 1);
            if (Same(id, current.Environment)) current.Environment = null;
            if (Same(id, current.Monitor["single"]?["_0"]?.GetValue<string>())) current.Monitor = RadioSession.Single(null);
            rxZoom.Remove(id);
        }
        await ConfigureAsync(current, prepared.Values, false);
        Interlocked.Exchange(ref audio!.Latest, null);
        BuildLower(current);
        dirty = true;
        CaptureEdit();
        UpdateTitle();
        if (!audio.IsPlaying) await PreviewAsync();
    }

    private async Task VerifyPlaybackAsync(string report, int seconds, string? wav)
    {
        var samples = new List<double>();
        long underrun = 0;
        double? recordedSeconds = null;
        var routes = new List<string>();
        string? error = null;
        try
        {
            if (audio == null || session?.FilePath == null)
                throw new InvalidOperationException(message ?? "Radio did not initialize.");
            audio.SetGain(0, true);
            renderMeasurements = samples;
            if (wav != null)
            {
                if (File.Exists(wav)) throw new IOException("The verification WAV path already exists.");
                audio.StartRecording(wav);
            }
            await TogglePlaybackAsync();
            if (wav == null) await Task.Delay(TimeSpan.FromSeconds(seconds));
            else
            {
                await Task.Delay(TimeSpan.FromSeconds(seconds / 3));
                routes.Add(audio.OutputStatus);
                audio.SelectDevice(RadioAudio.Devices().FirstOrDefault());
                await Task.Delay(TimeSpan.FromSeconds(seconds / 3));
                routes.Add(audio.OutputStatus);
                audio.SelectDevice(null);
                await Task.Delay(TimeSpan.FromSeconds(seconds - 2 * (seconds / 3)));
                routes.Add(audio.OutputStatus);
            }
            await audio.StopAsync();
            if (wav != null) recordedSeconds = await audio.StopRecordingAsync();
            underrun = audio.UnderrunFrames;
            error = audio.Failure?.Message;
        }
        catch (Exception failure)
        {
            error = failure.Message;
            if (audio != null)
            {
                await audio.StopAsync();
                try { await audio.StopRecordingAsync(); }
                catch (Exception recordingFailure) { Debug.WriteLine(recordingFailure); }
            }
        }

        try
        {
            samples.Sort();
            await using var file = new FileStream(report, FileMode.CreateNew);
            await JsonSerializer.SerializeAsync(file, new
            {
                renderer = RendererStatus, durationSeconds = seconds, periodsPresented = samples.Count,
                p95DrawMilliseconds = samples.Count == 0 ? (double?)null : samples[(int)((samples.Count - 1) * 0.95)],
                underrunFrames = underrun, error, recordedSeconds, routes,
                transmitters = session?.Transmitters.Count, receivers = session?.Receivers.Count
            });
        }
        finally { closeReady = true; Close(); }
    }

    private async Task OpenAsync()
    {
        if (room != null) { message = "Disconnect to open a local session."; return; }
        if (session == null || dirty && !ConfirmDiscard()) return;
        var picker = new OpenFileDialog { Filter = "AnaLine Radio session (*.analine)|*.analine" };
        if (picker.ShowDialog(DialogOwner) == true) await LoadAsync(picker.FileName);
    }

    private async Task LoadAsync(string path)
    {
        var loaded = await RadioSession.OpenAsync(path);
        var staged = new Dictionary<string, PreparedSource>(StringComparer.OrdinalIgnoreCase);
        var loadedReferences = new Dictionary<string, MediaReference>(StringComparer.OrdinalIgnoreCase);
        var missing = new List<string>();
        try
        {
            var ids = loaded.Transmitters.Select(x => Id(x!)).ToHashSet(StringComparer.OrdinalIgnoreCase);
            foreach (var source in loaded.Sources())
            {
                if (!ids.Contains(source.Id) || !loadedReferences.TryAdd(source.Id, source)) continue;
                string? file = source.Resolve(path);
                if (file == null) { missing.Add(source.Name); continue; }
                var resolved = source with { Path = file };
                staged.Add(source.Id, await mediaCache.PrepareAsync(resolved, file));
                loadedReferences[source.Id] = resolved;
            }
            if (audio!.IsPlaying) await TogglePlaybackAsync();
            freePanorama = loaded.Receivers.Count == 0;
            rxZoom.Clear();
            var packet = await ConfigureAsync(loaded, staged.Values, true);
            loaded.Settings = packet.Reply.Settings ?? throw new InvalidDataException("Radio worker returned no scene.");
        }
        catch
        {
            foreach (var source in staged.Values) mediaCache.Release(source);
            throw;
        }
        foreach (var source in prepared.Values) mediaCache.Release(source);
        prepared.Clear();
        references.Clear();
        foreach (var source in staged) prepared.Add(source.Key, source.Value);
        foreach (var source in loadedReferences) references.Add(source.Key, source.Value);
        session = loaded;
        editPending = dirty = false;
        audio!.SetGain(loaded.Volume, loaded.Muted);
        Interlocked.Exchange(ref audio.Latest, null);
        BuildScene();
        message = missing.Count > 0 ? "Missing media · " + string.Join(", ", missing) : "Opened " + Path.GetFileName(path);
        await PreviewAsync();
        ResetHistory();
    }

    private async Task SaveAsync()
    {
        if (room != null) { message = "Disconnect to save the local session."; return; }
        if (session == null) return;
        var picker = new SaveFileDialog
        {
            Filter = "AnaLine Radio session (*.analine)|*.analine", DefaultExt = ".analine",
            FileName = session.FilePath == null ? "Radio" : Path.GetFileNameWithoutExtension(session.FilePath)
        };
        if (picker.ShowDialog(DialogOwner) != true) return;
        await session.SaveAsync(picker.FileName, references.Values);
        dirty = false;
        lastEdit = cleanEdit = CaptureState();
        message = "Saved " + Path.GetFileName(picker.FileName);
        UpdateTitle();
    }

    private async Task ImportAsync(string id, System.Text.Json.Nodes.JsonObject station)
    {
        bool sstv = station["mode"]?.GetValue<string>() == "SSTV";
        var picker = new OpenFileDialog
        {
            Filter = sstv ? "Images|*.png;*.jpg;*.jpeg;*.bmp;*.webp" : "Audio|*.wav;*.mp3;*.ogg;*.flac;*.m4a;*.aac;*.wma;*.aiff"
        };
        if (picker.ShowDialog(DialogOwner) != true) return;
        await ImportFileAsync(id, sstv, picker.FileName);
    }

    private async Task ImportFileAsync(string id, bool sstv, string path)
    {
        var reference = new MediaReference(id, sstv ? "sstvImage" : "audio", path, "", Path.GetFileName(path));
        var source = await mediaCache.PrepareAsync(reference, path);
        try { await ConfigureAsync(session!, prepared.Values.Where(item => !Same(item.Id, id)).Append(source), false); }
        catch { mediaCache.Release(source); throw; }
        if (prepared.Remove(id, out var old)) mediaCache.Release(old);
        prepared[id] = source;
        references[id] = reference;
        MediaChanged(id);
    }

    private async Task ClearSourceAsync(string id)
    {
        if (!references.ContainsKey(id)) return;
        await ConfigureAsync(session!, prepared.Values.Where(item => !Same(item.Id, id)), false);
        if (prepared.Remove(id, out var source)) mediaCache.Release(source);
        references.Remove(id);
        MediaChanged(id);
    }

    private void MediaChanged(string id)
    {
        for (int index = 0; index < sourceLabels.Length; index++)
            if (sourceLabels[index] is { } label && Same(Id(session!.Transmitters[index]!), id)) label.Text = SourceTitle(id);
        if (scenePanel?.Title.EndsWith("Source & parameters", StringComparison.Ordinal) == true)
            scenePanel.Content = BuildInspector(session!);
        Changed();
    }

    private string SourceTitle(string id) => references.TryGetValue(id, out var source) ? source.Name : "Test source";

    private async Task RunAsync(Func<Task> action, bool exclusive = true)
    {
        if (closing || exclusive && busy) return;
        if (exclusive) { busy = true; root.IsEnabled = false; }
        try { await action(); }
        catch (Exception failure)
        {
            message = status.Text = failure.Message;
            Debug.WriteLine(failure);
        }
        finally
        {
            if (exclusive && !closing)
            {
                busy = false;
                root.IsEnabled = true;
                play.IsEnabled = audio != null;
                if (editPending) editTimer.Start();
            }
        }
    }

    private bool ConfirmDiscard() => MessageBox.Show(this, "Discard the unsaved changes to this Radio session?",
        "AnaLine Radio", MessageBoxButton.OKCancel, MessageBoxImage.Warning) == MessageBoxResult.OK;

    private async void HandleClosing(object? sender, CancelEventArgs args)
    {
        if (closeReady) return;
        if (closing || busy || dirty && !ConfirmDiscard()) { args.Cancel = true; return; }
        if (audio?.IsPlaying != true && audio?.IsRecording != true && room == null) return;
        args.Cancel = true;
        closing = true;
        try
        {
            if (room != null) await LeaveRoomAsync(null);
            await audio!.StopAsync();
            await audio.StopRecordingAsync();
        }
        catch (Exception failure) { MessageBox.Show(this, failure.Message, "Radio recording"); }
        finally { closeReady = true; Close(); }
    }

    private void HandleClosed(object? sender, EventArgs args)
    {
        closing = true;
        refresh.Stop();
        editTimer.Stop();
        roomTimer.Stop();
        StopRoomServer();
        foreach (var plot in rxPlots) plot?.Dispose();
        wideband?.Dispose();
        worker?.Dispose();
        mediaCache.Dispose();
    }
}
