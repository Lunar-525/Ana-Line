using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;

namespace AnaLine.Radio;

internal sealed partial class RadioDesk
{
    private sealed record SceneEdit(JsonObject Settings, JsonNode Monitor, string? Environment,
        string[] Solo, float Volume, bool Muted, string? Path, MediaReference[] Sources);

    private readonly List<SceneEdit> undo = [], redo = [];
    private SceneEdit? lastEdit;
    private SceneEdit? cleanEdit;
    private bool restoring;
    private readonly Dictionary<string, ClipPosition> clipPositions = new(StringComparer.OrdinalIgnoreCase);
    private Slider? clipSeek;
    private TextBlock? clipClock;
    private string? clipID;
    private bool updatingClipPosition;
    private bool clipSeekPending;
    private TextBlock? liveTelemetry;
    private AudioWaveform? telemetryScope;
    private Image? telemetryRaster;
    private int telemetryIndex = -1;
    private ReceiverTelemetry[] decoded = [];
    private readonly Button recordButton = new() { Content = "Record" };
    private readonly Button outputButton = new() { Content = "Output ⌄" };

    private void RefreshAudioControls()
    {
        if (audio == null) return;
        string target = audio.OutputStatus;
        if (!Equals(outputButton.ToolTip, target)) outputButton.ToolTip = target;
        if (audio.RecordingError is { } error)
        {
            message = status.Text = error.Message;
            if (!busy) _ = RunAsync(ToggleRecordingAsync);
        }
        else if (audio.IsPlaying && target.Contains("reconnecting", StringComparison.Ordinal))
            status.Text = target;
    }

    private void ShowAudioDevices()
    {
        if (audio == null) return;
        var menu = new ContextMenu { PlacementTarget = outputButton };
        Add("System default", null);
        foreach (var item in RadioAudio.Devices()) Add(item.Name, item);
        outputButton.ContextMenu = menu;
        menu.IsOpen = true;

        void Add(string name, RadioOutputDevice? device)
        {
            var item = new MenuItem { Header = name, IsCheckable = true, IsChecked = audio.Selected == device };
            item.Click += (_, _) =>
            {
                audio.SelectDevice(device);
                message = "Output · " + name;
                outputButton.ToolTip = name;
            };
            menu.Items.Add(item);
        }
    }

    private async Task ToggleRecordingAsync()
    {
        if (audio == null) return;
        if (audio.IsRecording)
        {
            recordButton.Content = "Record";
            double duration = await audio.StopRecordingAsync();
            message = $"Saved stereo WAV · {duration:F1} s";
            return;
        }
        var picker = new SaveFileDialog
        {
            Filter = "Stereo PCM WAV (*.wav)|*.wav", DefaultExt = ".wav", FileName = "Radio recording.wav"
        };
        if (picker.ShowDialog(DialogOwner) != true) return;
        if (!audio.IsPlaying) await TogglePlaybackAsync();
        audio.StartRecording(picker.FileName);
        recordButton.Content = "Stop REC";
    }

    private UIElement ClipNavigator(string id)
    {
        clipID = id;
        clipSeekPending = false;
        var row = new DockPanel { Margin = new Thickness(0, 5, 0, 0) };
        var clock = clipClock = Text("Clip position", 11, Muted);
        clock.Width = 115;
        row.Children.Add(Docked(clock, Dock.Left));
        var slider = clipSeek = new Slider { Minimum = 0, Maximum = 1, SmallChange = 0.05, Height = 20, IsEnabled = false };
        AutomationProperties.SetName(slider, "TX source position");
        slider.ValueChanged += (_, _) =>
        {
            if (!updatingClipPosition) clipSeekPending = true;
        };
        var seek = Button("Seek", async () =>
        {
            if (!slider.IsEnabled) return;
            var packet = await worker!.SendAsync(new { operation = "seekSource", sourceID = id, positionSeconds = slider.Value });
            if (room != null) networkSeeks[id] = slider.Value;
            clipSeekPending = false;
            ApplyTelemetry(packet.Reply);
            if (audio?.IsPlaying != true) await PreviewAsync();
        });
        row.Children.Add(Docked(seek, Dock.Right));
        row.Children.Add(slider);
        UpdateClipNavigator();
        return row;
    }

    private void UpdateClipNavigator()
    {
        if (clipID == null || clipSeek == null || clipClock == null ||
            !clipPositions.TryGetValue(clipID, out var clip)) return;
        updatingClipPosition = true;
        clipSeek.IsEnabled = clip.Duration > 0;
        clipSeek.Maximum = clip.Duration;
        if (!clipSeekPending && !clipSeek.IsMouseCaptureWithin) clipSeek.Value = clip.Position;
        updatingClipPosition = false;
        clipClock.Text = $"{clip.Position:F1} / {clip.Duration:F1} s";
    }

    private void ApplyTelemetry(Reply reply)
    {
        if (reply.ClipPositions is { } clips)
        {
            clipPositions.Clear();
            foreach (var clip in clips) clipPositions[clip.Id] = clip;
            UpdateClipNavigator();
        }
        if (reply.Telemetry is not { } telemetry) return;
        decoded = telemetry;
        for (int i = 0; i < Math.Min(messageViews.Length, telemetry.Length); i++)
            if (messageViews[i] is { } text && telemetry[i].History.Length > 0)
                text.Text = string.Join("\n", telemetry[i].History);
        UpdateTelemetryPanel();
    }

    private void ShowTelemetry(int index)
    {
        scenePanel?.Close();
        telemetryIndex = index;
        var root = new DockPanel { Margin = new Thickness(8) };
        var scope = telemetryScope = new AudioWaveform { Height = 60 };
        root.Children.Add(Docked(scope, Dock.Bottom));
        var raster = telemetryRaster = new Image { Height = 60, Stretch = System.Windows.Media.Stretch.Uniform, Visibility = Visibility.Collapsed };
        root.Children.Add(Docked(raster, Dock.Bottom));
        liveTelemetry = Text("Waiting for telemetry…", 12, Muted);
        liveTelemetry.TextWrapping = TextWrapping.Wrap;
        root.Children.Add(new ScrollViewer { Content = liveTelemetry, MaxHeight = 380, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        ShowPanel($"RX {index + 1} · Decoder telemetry", root, 480);
        scenePanel!.Closed += (_, _) => { liveTelemetry = null; telemetryScope = null; telemetryRaster = null; telemetryIndex = -1; };
        UpdateTelemetryPanel();
    }

    private void UpdateTelemetryPanel()
    {
        if (liveTelemetry == null || telemetryIndex < 0 || telemetryIndex >= decoded.Length) return;
        var value = decoded[telemetryIndex];
        var rows = value.Indicators.OrderBy(item => item.Key).Select(item => $"{item.Key}  {item.Value}")
            .Concat(value.Measurements.OrderBy(item => item.Key).Select(item => $"{item.Key}  {item.Value:0.##}"))
            .Concat(value.History).Concat(value.Events);
        string text = string.Join("\n", rows);
        liveTelemetry.Text = text.Length > 0 ? text : "No decoder telemetry for the current signal.";
        if (telemetryRaster is { } raster)
        {
            raster.Visibility = Visibility.Collapsed;
            if (value.Raster is { Length: > 0 } data && data.Length % 14 == 0)
            {
                int width = data.Length / 14;
                var pixels = new byte[data.Length];
                for (int x = 0; x < width; x++)
                    for (int y = 0; y < 14; y++) pixels[y * width + x] = data[x * 14 + 13 - y];
                var frame = BitmapSource.Create(width, 14, 96, 96, PixelFormats.Gray8, null, pixels, width);
                frame.Freeze();
                raster.Source = frame;
                raster.Visibility = Visibility.Visible;
            }
        }
        if (telemetryScope == null) return;
        telemetryScope.Visibility = value.Scope.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (value.Scope.Length > 0)
        {
            float extent = Math.Max(1, value.Scope.Max(Math.Abs));
            telemetryScope.Push(value.Scope.Select(x => x / extent).ToArray());
        }
    }

    private static readonly string[] DemoNames =
    [
        "Co-channel Crosstalk", "Adjacent-channel Selectivity", "FM Capture Effect", "Cross-band 2D Propagation",
        "WFM Stereo + RDS", "RTTY 45.45 / 170 Hz", "APRS 1200 Packet", "POCSAG 1200 Pager",
        "BPSK31 Varicode", "LoRa SF7 / 128 kHz", "DSB-SC Costas Loop", "SSTV Robot36 ISS",
        "FT8 Lab 4×", "4-FSK / C4FM"
    ];

    private Button DemoMenu() => ActionMenu("Demos ⌄", DemoNames.Select((name, index) =>
        (name, (Action)(() => _ = RunAsync(() => LoadDemoAsync(index))))));

    private async Task LoadDemoAsync(int index)
    {
        if (room != null) { message = "Disconnect to load a local demo."; return; }
        if (session == null) return;
        var response = (await worker!.SendAsync(new { operation = "demo", demo = index })).Reply;
        var settings = response.Settings ?? throw new InvalidDataException("The demo returned no scene.");
        var previous = CaptureState();
        await ApplyStateAsync(new(settings, RadioSession.Single(null), null, [], session.Volume, session.Muted, null, []), reset: true);
        undo.Add(previous);
        if (undo.Count > 128) undo.RemoveAt(0);
        redo.Clear();
        lastEdit = CaptureState();
        message = DemoNames[index];
    }

    private SceneEdit CaptureState()
    {
        var current = session!;
        return new(current.Settings.DeepClone().AsObject(), current.Monitor.DeepClone(), current.Environment,
            current.Soloed.OrderBy(id => id, StringComparer.OrdinalIgnoreCase).ToArray(),
            current.Volume, current.Muted, current.FilePath,
            references.Values.OrderBy(source => source.Id, StringComparer.OrdinalIgnoreCase).ToArray());
    }

    private void ResetHistory()
    {
        undo.Clear();
        redo.Clear();
        lastEdit = cleanEdit = session == null ? null : CaptureState();
    }

    private void CaptureEdit()
    {
        if (restoring || session == null) return;
        var now = CaptureState();
        if (lastEdit is { } previous && !SameState(previous, now))
        {
            undo.Add(previous);
            if (undo.Count > 128) undo.RemoveAt(0);
            redo.Clear();
        }
        lastEdit = now;
        dirty = cleanEdit is not { } saved || !SameState(saved, now);
    }

    private static bool SameState(SceneEdit a, SceneEdit b)
        => JsonNode.DeepEquals(a.Settings, b.Settings) && JsonNode.DeepEquals(a.Monitor, b.Monitor) &&
           a.Environment == b.Environment && a.Volume == b.Volume && a.Muted == b.Muted &&
           String.Equals(a.Path, b.Path, StringComparison.OrdinalIgnoreCase) &&
           a.Solo.SequenceEqual(b.Solo) && a.Sources.SequenceEqual(b.Sources);

    private async Task StepHistoryAsync(bool forward)
    {
        if (room != null) { message = "Local scene history is available after disconnecting."; return; }
        if (session == null) return;
        var from = forward ? redo : undo;
        var to = forward ? undo : redo;
        if (from.Count == 0) { message = forward ? "Nothing to redo" : "Nothing to undo"; return; }
        var current = CaptureState();
        await ApplyStateAsync(from[^1]);
        from.RemoveAt(from.Count - 1);
        to.Add(current);
        lastEdit = CaptureState();
        message = forward ? "Redid scene edit" : "Undid scene edit";
    }

    private async Task ApplyStateAsync(SceneEdit edit, bool reset = false)
    {
        var candidate = new RadioSession(edit.Settings.DeepClone().AsObject())
        {
            FilePath = edit.Path, Monitor = edit.Monitor.DeepClone(), Environment = edit.Environment,
            Volume = edit.Volume, Muted = edit.Muted
        };
        candidate.SetSoloed(edit.Solo);
        var staged = new Dictionary<string, PreparedSource>(StringComparer.OrdinalIgnoreCase);
        var fresh = new List<PreparedSource>();
        bool resume = reset && audio?.IsPlaying == true;
        try
        {
            foreach (var source in edit.Sources)
            {
                if (prepared.TryGetValue(source.Id, out var cached) &&
                    references.TryGetValue(source.Id, out var previous) && previous == source)
                {
                    staged[source.Id] = cached;
                    continue;
                }
                string? path = File.Exists(source.Path) ? source.Path : edit.Path == null ? null : source.Resolve(edit.Path);
                if (path == null) continue;
                var clip = await mediaCache.PrepareAsync(source, path);
                staged[source.Id] = clip;
                fresh.Add(clip);
            }
            if (resume) await audio!.StopAsync();
            await ConfigureAsync(candidate, staged.Values, reset);
        }
        catch
        {
            foreach (var clip in fresh) mediaCache.Release(clip);
            if (resume && !audio!.IsPlaying) audio.Start();
            throw;
        }
        foreach (var clip in prepared.Values)
            if (!staged.TryGetValue(clip.Id, out var retained) || retained != clip) mediaCache.Release(clip);
        prepared.Clear();
        references.Clear();
        foreach (var source in edit.Sources) references[source.Id] = source;
        foreach (var clip in staged.Values) prepared[clip.Id] = clip;
        restoring = true;
        try
        {
            session = candidate;
            editPending = false;
            dirty = cleanEdit is not { } saved || !SameState(saved, edit);
            freePanorama = candidate.Receivers.Count == 0;
            audio!.SetGain(candidate.Volume, candidate.Muted);
            Interlocked.Exchange(ref audio.Latest, null);
            BuildScene();
            if (resume) audio.Start();
            else if (!audio.IsPlaying) await PreviewAsync();
        }
        finally { restoring = false; }
    }

    private void EditModeParameters(JsonObject station, string label)
    {
        string mode = station["mode"]!.GetValue<string>();
        string key = mode.ToUpperInvariant() switch
        {
            "USB" or "LSB" => "ssb",
            "DSB-SC" => "dsbsc",
            "PSK31" or "PSK63" or "PSK125" => "psk31",
            "FT4" or "WSPR" or "JT65" or "JT9" or "JS8" or "OLIVIA" or "CONTESTIA"
                or "MFSK16" or "MT63" or "HELLSCHREIBER" or "THOR" or "DOMINOEX" => "amateur",
            _ => mode.ToLowerInvariant()
        };
        var parameters = station["parameters"]?.AsObject();
        if (parameters?[key] is not JsonObject existing)
        {
            message = $"No parameters exposed for {mode}.";
            return;
        }
        var draft = existing.DeepClone().AsObject();
        var fields = new StackPanel { Margin = new Thickness(7) };
        var controls = new Dictionary<string, TextBox>();
        foreach (var item in draft)
        {
            if (item.Value == null) continue;
            fields.Children.Add(Text(item.Key, 11, Muted));
            var input = new TextBox
            {
                Text = item.Value.GetValueKind() == JsonValueKind.String ? item.Value.GetValue<string>() : item.Value.ToJsonString(),
                HorizontalContentAlignment = HorizontalAlignment.Left
            };
            AutomationProperties.SetName(input, item.Key);
            controls[item.Key] = input;
            fields.Children.Add(input);
        }
        fields.Children.Add(Button("Apply", async () =>
        {
            foreach (var (name, input) in controls)
            {
                var previous = draft[name]!;
                var kind = previous.GetValueKind();
                var updated = kind == JsonValueKind.String ? JsonValue.Create(input.Text) : JsonNode.Parse(input.Text);
                if (updated == null || (kind is JsonValueKind.True or JsonValueKind.False
                        ? updated.GetValueKind() is not (JsonValueKind.True or JsonValueKind.False)
                        : updated.GetValueKind() != kind))
                    throw new InvalidDataException($"Invalid value for {name}.");
                draft[name] = updated;
            }
            var candidate = session!.Settings.DeepClone().AsObject();
            var stationID = Id(station);
            var target = candidate["transmitters"]!.AsArray().Concat(candidate["receivers"]!.AsArray())
                .First(node => Same(Id(node!), stationID))!;
            target["parameters"]![key] = draft.DeepClone();
            await worker!.SendAsync(new { operation = "validate", settings = candidate });
            parameters[key] = draft.DeepClone();
            Changed();
            scenePanel?.Close();
        }));
        ShowPanel($"{label} · {mode} parameters", new ScrollViewer { Content = fields, MaxHeight = 495 }, 375);
    }
}
