using System.Globalization;
using System.Text.Json.Nodes;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Windows.Globalization.NumberFormatting;
using Windows.Storage.Pickers;
using Windows.UI;
using WinRT.Interop;

namespace AnaLine.Radio;

internal sealed class RadioWindow : Window
{
    private static readonly Color Ink = Color.FromArgb(255, 219, 231, 240);
    private static readonly Color Muted = Color.FromArgb(255, 148, 172, 190);
    private static readonly Color Surface = Color.FromArgb(255, 17, 28, 41);
    private static readonly Color Edge = Color.FromArgb(255, 42, 63, 80);
    private static readonly Color Teal = Color.FromArgb(255, 77, 226, 190);
    private static readonly Color Amber = Color.FromArgb(255, 252, 178, 94);
    private static readonly CultureInfo Invariant = CultureInfo.InvariantCulture;
    private readonly StackPanel root = new() { Spacing = 14, Padding = new Thickness(18, 13, 18, 16), RequestedTheme = ElementTheme.Dark };
    private readonly StackPanel deck = new() { Spacing = 12 };
    private readonly TextBlock status = Text("Starting Radio engine…", 13, Muted);
    private readonly TextBlock title = Text("Radio", 24);
    private readonly Button play = new() { Content = "Play", MinWidth = 90, IsEnabled = false };
    private readonly MediaCache mediaCache = new();
    private readonly DispatcherQueueTimer refresh;
    private readonly DispatcherQueueTimer edits;
    private readonly Dictionary<string, MediaReference> references = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, PreparedSource> prepared = new(StringComparer.OrdinalIgnoreCase);
    private Spectrum[] spectra = [];
    private Waterfall[] waterfalls = [];
    private TextBlock[] levels = [];
    private TextBlock[] bands = [];
    private NumberBox[] tuners = [];
    private Waterfall? wideband;
    private TextBlock? widebandAxis;
    private CanvasControl? map;
    private RadioWorker? worker;
    private RadioAudio? audio;
    private RadioSession? session;
    private string[] modes = [];
    private bool busy;
    private bool closing;
    private bool dirty;
    private bool applying;
    private bool editPending;
    private bool confirmedClose;
    private string? message;

    public RadioWindow()
    {
        Title = "AnaLine · Radio";
        var hwnd = WindowNative.GetWindowHandle(this);
        var appWindow = AppWindow.GetFromWindowId(Win32Interop.GetWindowIdFromWindow(hwnd));
        appWindow.Resize(new Windows.Graphics.SizeInt32(1420, 940));
        appWindow.Closing += async (_, args) =>
        {
            if (!dirty || confirmedClose) return;
            args.Cancel = true;
            await RunAsync(async () =>
            {
                if (!await ConfirmDiscardAsync("Discard and close")) return;
                confirmedClose = true;
                Close();
            });
        };
        var shell = new Grid { Background = Brush(Color.FromArgb(255, 10, 18, 28)), RequestedTheme = ElementTheme.Dark };
        shell.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        shell.RowDefinitions.Add(new RowDefinition());
        shell.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var scroll = new ScrollViewer { Content = root, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetRow(scroll, 1);
        shell.Children.Add(scroll);
        Content = shell;

        var header = new Grid { ColumnSpacing = 12, Padding = new Thickness(18, 12, 18, 4) };
        header.ColumnDefinitions.Add(new ColumnDefinition());
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.Children.Add(title);
        var transport = Horizontal();
        transport.Children.Add(Button("Open", OpenAsync));
        transport.Children.Add(Button("Save as", SaveAsync));
        play.Click += async (_, _) => await RunAsync(TogglePlaybackAsync);
        transport.Children.Add(play);
        Grid.SetColumn(transport, 1);
        header.Children.Add(transport);
        shell.Children.Add(header);
        root.Children.Add(deck);
        var footer = new Border { Child = status, Padding = new Thickness(18, 7, 18, 9), Background = Brush(Surface) };
        Grid.SetRow(footer, 2);
        shell.Children.Add(footer);

        edits = DispatcherQueue.CreateTimer();
        edits.Interval = TimeSpan.FromMilliseconds(75);
        edits.IsRepeating = false;
        edits.Tick += async (_, _) => await RunAsync(ApplyEditsAsync, exclusive: false);
        refresh = DispatcherQueue.CreateTimer();
        refresh.Interval = TimeSpan.FromMilliseconds(62);
        refresh.Tick += (_, _) => Refresh();
        scroll.Loaded += async (_, _) =>
        {
            if (worker == null && !busy) await RunAsync(InitializeAsync);
        };
        Closed += async (_, _) =>
        {
            closing = true;
            edits.Stop();
            refresh.Stop();
            try { if (audio != null) await audio.StopAsync(); }
            finally
            {
                ReleasePlots();
                worker?.Dispose();
                mediaCache.Dispose();
            }
        };
    }

    private async Task InitializeAsync()
    {
        worker = new RadioWorker();
        var hello = (await worker.SendAsync(new { operation = "hello" })).Reply;
        modes = hello.Modes ?? [];
        session = new RadioSession(hello.Settings ?? throw new InvalidDataException("Missing default scene."));
        audio = new RadioAudio(worker);
        audio.SetGain(session.Volume, session.Muted);
        BuildDeck();
        play.IsEnabled = true;
        refresh.Start();
        message = "WDM · WaveOut   |   Local scene";
        await PreviewAsync();
    }

    private void BuildDeck()
    {
        var current = session!;
        ReleasePlots();
        deck.Children.Clear();

        var mixerHeading = Horizontal();
        mixerHeading.Children.Add(Text("Transmitters", 16));
        mixerHeading.Children.Add(Text("16 fixed slots", 12, Muted));
        deck.Children.Add(mixerHeading);
        var rack = Horizontal(8);
        spectra = new Spectrum[16];
        for (int index = 0; index < spectra.Length; index++)
        {
            var station = current.Transmitters[index]!.AsObject();
            string id = Id(station);
            var panel = new StackPanel { Spacing = 6 };
            var header = Horizontal(6);
            header.Children.Add(Text($"TX {index + 1:00}", 14, Teal));
            header.Children.Add(Power(station, $"TX {index + 1} power"));
            var solo = new ToggleButton { Content = "S", IsChecked = current.Soloed.Contains(id), Padding = new Thickness(5, 1, 5, 1) };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(solo, $"Solo TX {index + 1}");
            solo.Click += (_, _) =>
            {
                var ids = current.Soloed;
                if (solo.IsChecked == true) ids.Add(id); else ids.Remove(id);
                current.SetSoloed(ids);
                Changed();
            };
            header.Children.Add(solo);
            panel.Children.Add(header);
            var plot = spectra[index] = new Spectrum();
            panel.Children.Add(plot.Canvas);
            panel.Children.Add(Mode(station));
            panel.Children.Add(Frequency(station, "carrierHz"));
            panel.Children.Add(Number("Drive · dB", station, "powerDB", -60, 12, 1));
            var source = Text(references.TryGetValue(id, out var media) ? media.Name : "Test source", 11, Muted);
            source.TextTrimming = TextTrimming.CharacterEllipsis;
            panel.Children.Add(source);
            var buttons = Horizontal(5);
            buttons.Children.Add(Button("Import", () => ImportAsync(id, station, source)));
            buttons.Children.Add(Button("Clear", () => ClearSourceAsync(id, source)));
            panel.Children.Add(buttons);
            rack.Children.Add(Card(panel, 155));
        }
        deck.Children.Add(new ScrollViewer
        {
            Content = rack, HorizontalScrollMode = ScrollMode.Enabled,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Visible,
            VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled
        });

        var lower = new Grid { ColumnSpacing = 10 };
        lower.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0.9, GridUnitType.Star), MinWidth = 175 });
        lower.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(2.1, GridUnitType.Star), MinWidth = 420 });
        lower.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1.1, GridUnitType.Star), MinWidth = 220 });
        deck.Children.Add(lower);
        lower.Children.Add(BuildEnvironment(current));
        var receivers = BuildReceivers(current);
        Grid.SetColumn(receivers, 1);
        lower.Children.Add(receivers);
        var panorama = BuildPanorama(current);
        Grid.SetColumn(panorama, 2);
        lower.Children.Add(panorama);
    }

    private Border BuildEnvironment(RadioSession current)
    {
        var panel = new StackPanel { Spacing = 10 };
        panel.Children.Add(Text("Propagation", 16));
        map = new CanvasControl { Height = 210, ClearColor = Color.FromArgb(255, 7, 14, 23) };
        map.Draw += (sender, args) =>
        {
            float w = (float)sender.ActualWidth, h = (float)sender.ActualHeight;
            var draw = args.DrawingSession;
            for (int i = 1; i <= 5; i++)
                draw.DrawCircle(w / 2, h / 2, i * Math.Min(w, h) / 12, Edge);
            draw.DrawLine(0, h / 2, w, h / 2, Edge);
            draw.DrawLine(w / 2, 0, w / 2, h, Edge);
            void Stations(JsonArray stations, Color color)
            {
                for (int n = 0; n < stations.Count; n++)
                {
                    var station = stations[n]!;
                    if (station["enabled"]?.GetValue<bool>() != true) continue;
                    float x = (float)(station["positionKm"]?.GetValue<double>() ?? 0);
                    float y = (float)(station["positionYKm"]?.GetValue<double>() ?? 0);
                    float px = w * (0.5f + x / 24), py = h * (0.5f - y / 24);
                    draw.FillCircle(px, py, 3.5f, color);
                    draw.DrawText((n + 1).ToString(Invariant), px + 5, py - 12, color);
                }
            }
            Stations(current.Transmitters, Teal);
            Stations(current.Receivers, Amber);
        };
        panel.Children.Add(map);
        panel.Children.Add(Number("Noise floor · dB", current.Settings, "noiseDB", -120, -20, 1));
        panel.Children.Add(Number("Echo gain", current.Settings, "echoGain", 0, 0.8, 0.05));
        panel.Children.Add(Number("Echo delay · µs", current.Settings, "echoDelayMicroseconds", 0, 1000, 5));
        return Card(panel);
    }

    private StackPanel BuildReceivers(RadioSession current)
    {
        var panel = new StackPanel { Spacing = 8 };
        panel.Children.Add(Text("Receivers", 16));
        var grid = new Grid { ColumnSpacing = 8, RowSpacing = 8 };
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        panel.Children.Add(grid);
        waterfalls = new Waterfall[4];
        levels = new TextBlock[4];
        bands = new TextBlock[4];
        tuners = new NumberBox[4];
        for (int i = 0; i < 4; i++)
        {
            var rx = current.Receivers[i]!.AsObject();
            var content = new StackPanel { Spacing = 6 };
            var head = Horizontal(9);
            head.Children.Add(Text($"RX {i + 1}", 14, Amber));
            head.Children.Add(Power(rx, $"RX {i + 1} power"));
            levels[i] = Text("— dB", 12, Muted);
            head.Children.Add(levels[i]);
            content.Children.Add(head);
            var waterfall = waterfalls[i] = new Waterfall(91);
            content.Children.Add(waterfall.Canvas);
            content.Children.Add(bands[i] = Text("Tuned spectrum", 11, Muted));
            var controls = new Grid { ColumnSpacing = 6 };
            controls.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0.9, GridUnitType.Star) });
            controls.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1.5, GridUnitType.Star) });
            controls.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0.8, GridUnitType.Star) });
            controls.Children.Add(Mode(rx, "Mode"));
            var tuner = tuners[i] = Number("MHz", rx, "tuningHz", 1.8, 3000, 0.001, 1e6);
            Grid.SetColumn(tuner, 1);
            controls.Children.Add(tuner);
            var gain = Number("Gain · dB", rx, "gainDB", -24, 24, 1);
            gain.SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Hidden;
            Grid.SetColumn(gain, 2);
            controls.Children.Add(gain);
            content.Children.Add(controls);
            var card = Card(content);
            Grid.SetColumn(card, i % 2);
            Grid.SetRow(card, i / 2);
            grid.Children.Add(card);
        }
        return panel;
    }

    private Border BuildPanorama(RadioSession current)
    {
        var panel = new StackPanel { Spacing = 10 };
        panel.Children.Add(Text("RF environment", 16));
        string[] choices = ["RX 1", "RX 2", "RX 3", "RX 4"];
        var receiverIds = current.Receivers.Select(x => Id(x!)).ToArray();
        int environment = Array.FindIndex(receiverIds, id => Same(id, current.Environment));
        var anchor = new ComboBox { Header = "Observation", ItemsSource = choices, SelectedIndex = Math.Max(0, environment), HorizontalAlignment = HorizontalAlignment.Stretch };
        anchor.SelectionChanged += (_, _) =>
        {
            if (anchor.SelectedIndex < 0) return;
            current.Environment = receiverIds[anchor.SelectedIndex];
            wideband?.Clear();
            Changed();
        };
        panel.Children.Add(anchor);
        var plot = wideband = new Waterfall(232);
        panel.Children.Add(plot.Canvas);
        widebandAxis = Text("Wideband RF", 11, Muted);
        panel.Children.Add(widebandAxis);
        ToolTipService.SetToolTip(plot.Canvas, "Click to tune the selected receiver");
        plot.Canvas.Tapped += (_, args) =>
        {
            if (plot.SpanHz == 0 || plot.Canvas.ActualWidth <= 0) return;
            var x = args.GetPosition(plot.Canvas).X;
            var frequency = plot.CenterHz + (x / plot.Canvas.ActualWidth - 0.5) * plot.SpanHz;
            tuners[anchor.SelectedIndex].Value = Math.Clamp(frequency / 1e6, 1.8, 3000);
        };

        string[] monitors = ["All receivers", .. choices];
        var chosen = current.Monitor["single"]?["_0"]?.GetValue<string>();
        var monitor = new ComboBox
        {
            Header = "Listen", ItemsSource = monitors, HorizontalAlignment = HorizontalAlignment.Stretch,
            SelectedIndex = current.Monitor["all"] != null ? 0 : Math.Max(0, Array.FindIndex(receiverIds, id => Same(id, chosen))) + 1
        };
        monitor.SelectionChanged += (_, _) =>
        {
            if (monitor.SelectedIndex < 0) return;
            current.Monitor = monitor.SelectedIndex == 0 ? RadioSession.All() : RadioSession.Single(receiverIds[monitor.SelectedIndex - 1]);
            Changed();
        };
        panel.Children.Add(monitor);
        var volume = new Slider { Header = "Volume", Minimum = 0, Maximum = 1, StepFrequency = 0.01, Value = current.Volume };
        volume.ValueChanged += (_, args) => { current.Volume = (float)args.NewValue; ChangeGain(); };
        panel.Children.Add(volume);
        var mute = new CheckBox { Content = "Mute", IsChecked = current.Muted };
        mute.Click += (_, _) => { current.Muted = mute.IsChecked == true; ChangeGain(); };
        panel.Children.Add(mute);
        return Card(panel);
    }

    private void ReleasePlots()
    {
        foreach (var spectrum in spectra) spectrum.Canvas.RemoveFromVisualTree();
        foreach (var waterfall in waterfalls) waterfall.Dispose();
        wideband?.Dispose();
        wideband = null;
        map?.RemoveFromVisualTree();
        map = null;
    }

    private void Refresh()
    {
        if (audio == null) return;
        var packet = Interlocked.Exchange(ref audio.Latest, null);
        if (packet != null)
        {
            Render(packet);
            double time = (packet.Reply.AudioCursor ?? 0) / 48_000.0;
            status.Text = $"WDM · WaveOut   |   {TimeSpan.FromSeconds(time):hh\\:mm\\:ss}   |   DSP {packet.Reply.Milliseconds:F1} ms   |   Underrun {audio.UnderrunFrames:N0} frames";
        }
        if (audio.Failure != null) status.Text = audio.Failure.Message;
        else if (!audio.IsPlaying && message != null) status.Text = message;
    }

    private void Render(Packet packet)
    {
        if (packet.Reply.Levels is { } measured)
            for (int i = 0; i < Math.Min(levels.Length, measured.Length); i++)
                levels[i].Text = $"{measured[i]:F0} dB";
        int offset = 0;
        foreach (var trace in packet.Reply.Traces ?? [])
        {
            if (trace.Bins <= 0 || offset + trace.Bins > packet.Spectrum.Length) break;
            var samples = packet.Spectrum.AsSpan(offset, trace.Bins).ToArray();
            offset += trace.Bins;
            if (trace.Slot is >= 0 and < 16) spectra[trace.Slot].Push(samples);
            else if (trace.Slot is >= 16 and < 20)
            {
                waterfalls[trace.Slot - 16].Push(trace, samples);
                bands[trace.Slot - 16].Text = Band(trace);
            }
            else if (trace.Slot == 20)
            {
                wideband?.Push(trace, samples);
                if (widebandAxis != null) widebandAxis.Text = Band(trace);
            }
        }
    }

    private static string Band(Trace trace) => $"{trace.CenterHz / 1e6:F3} MHz   ·   {trace.SampleRate / 1000:F0} kHz";
    private static string Id(JsonNode node) => node["id"]!.GetValue<string>();
    private static bool Same(string a, string? b) => a.Equals(b, StringComparison.OrdinalIgnoreCase);

    private void Changed()
    {
        dirty = true;
        UpdateTitle();
        editPending = true;
        edits.Stop();
        edits.Start();
        map?.Invalidate();
    }

    private void ChangeGain()
    {
        audio!.SetGain(session!.Volume, session.Muted);
        dirty = true;
        UpdateTitle();
    }

    private void UpdateTitle()
    {
        string name = session?.FilePath is { } path ? Path.GetFileNameWithoutExtension(path) : "Radio";
        title.Text = dirty ? name + " *" : name;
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
            if (editPending) edits.Start();
        }
    }

    private Task<Packet> ConfigureAsync(RadioSession current, IEnumerable<PreparedSource> sources, bool reset)
        => worker!.SendAsync(new
        {
            operation = "configure", settings = current.Settings.DeepClone(), monitor = current.Monitor.DeepClone(),
            sources = sources.ToArray(), environmentRX = current.Environment, soloedTX = current.Soloed, reset
        });

    private async Task PreviewAsync()
    {
        var preview = await worker!.SendAsync(new { operation = "render", measure = true });
        if (!closing) Render(preview);
    }

    private async Task TogglePlaybackAsync()
    {
        if (audio!.IsPlaying)
        {
            await audio.StopAsync();
            play.Content = "Play";
            message = $"Paused   |   Underrun {audio.UnderrunFrames:N0} frames";
        }
        else
        {
            await ConfigureAsync(session!, prepared.Values, false);
            editPending = false;
            audio.Start();
            play.Content = "Pause";
        }
    }

    private async Task OpenAsync()
    {
        if (session == null) return;
        if (dirty && !await ConfirmDiscardAsync("Discard and open")) return;
        var picker = OpenPicker([".analine"]);
        var file = await picker.PickSingleFileAsync();
        if (file == null) return;
        var loaded = await RadioSession.OpenAsync(file.Path);
        var staged = new Dictionary<string, PreparedSource>(StringComparer.OrdinalIgnoreCase);
        var loadedReferences = new Dictionary<string, MediaReference>(StringComparer.OrdinalIgnoreCase);
        var missing = new List<string>();
        try
        {
            var ids = loaded.Transmitters.Select(x => Id(x!)).ToHashSet(StringComparer.OrdinalIgnoreCase);
            foreach (var source in loaded.Sources())
            {
                if (!ids.Contains(source.Id) || !loadedReferences.TryAdd(source.Id, source)) continue;
                string? path = source.Resolve(file.Path);
                if (path == null) { missing.Add(source.Name); continue; }
                var resolved = source with { Path = path };
                staged.Add(source.Id, await mediaCache.PrepareAsync(resolved, path));
                loadedReferences[source.Id] = resolved;
            }
            if (audio!.IsPlaying) await TogglePlaybackAsync();
            var response = await ConfigureAsync(loaded, staged.Values, true);
            loaded.Settings = response.Reply.Settings ?? throw new InvalidDataException("Engine did not return the session.");
        }
        catch
        {
            foreach (var source in staged.Values) mediaCache.Release(source);
            throw;
        }
        foreach (var source in prepared.Values) mediaCache.Release(source);
        prepared.Clear();
        references.Clear();
        foreach (var item in staged) prepared.Add(item.Key, item.Value);
        foreach (var item in loadedReferences) references.Add(item.Key, item.Value);
        session = loaded;
        editPending = dirty = false;
        audio!.SetGain(loaded.Volume, loaded.Muted);
        UpdateTitle();
        BuildDeck();
        Interlocked.Exchange(ref audio.Latest, null);
        message = missing.Count > 0 ? "Missing media · " + string.Join(", ", missing) : "Opened " + file.Name;
        await PreviewAsync();
    }

    private async Task SaveAsync()
    {
        if (session == null) return;
        var picker = new FileSavePicker { SuggestedFileName = session.FilePath == null ? "Radio" : Path.GetFileNameWithoutExtension(session.FilePath) };
        picker.FileTypeChoices.Add("AnaLine Radio session", [".analine"]);
        InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(this));
        var file = await picker.PickSaveFileAsync();
        if (file == null) return;
        await session.SaveAsync(file.Path, references.Values);
        dirty = false;
        message = "Saved " + file.Name;
        UpdateTitle();
    }

    private async Task ImportAsync(string id, JsonObject station, TextBlock label)
    {
        bool sstv = station["mode"]?.GetValue<string>() == "SSTV";
        var picker = OpenPicker(sstv ? [".png", ".jpg", ".jpeg", ".bmp", ".webp"] : [".wav", ".mp3", ".flac", ".m4a", ".aac", ".wma", ".aiff"]);
        var file = await picker.PickSingleFileAsync();
        if (file == null) return;
        var reference = new MediaReference(id, sstv ? "sstvImage" : "audio", file.Path, "", file.Name);
        var source = await mediaCache.PrepareAsync(reference, file.Path);
        var candidates = prepared.Values.Where(item => !Same(item.Id, id)).Append(source);
        try { await ConfigureAsync(session!, candidates, false); }
        catch { mediaCache.Release(source); throw; }
        if (prepared.Remove(id, out var old)) mediaCache.Release(old);
        prepared[id] = source;
        references[id] = reference;
        label.Text = file.Name;
        Changed();
    }

    private async Task ClearSourceAsync(string id, TextBlock label)
    {
        if (!references.ContainsKey(id)) return;
        await ConfigureAsync(session!, prepared.Values.Where(item => !Same(item.Id, id)), false);
        if (prepared.Remove(id, out var source)) mediaCache.Release(source);
        references.Remove(id);
        label.Text = "Test source";
        Changed();
    }

    private FileOpenPicker OpenPicker(string[] filters)
    {
        var picker = new FileOpenPicker();
        foreach (string filter in filters) picker.FileTypeFilter.Add(filter);
        InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(this));
        return picker;
    }

    private async Task<bool> ConfirmDiscardAsync(string primary)
    {
        var confirm = new ContentDialog
        {
            Title = "Discard unsaved edits?", Content = "The current Radio session has unsaved changes.",
            PrimaryButtonText = primary, CloseButtonText = "Cancel", XamlRoot = root.XamlRoot
        };
        return await confirm.ShowAsync() == ContentDialogResult.Primary;
    }

    private async Task RunAsync(Func<Task> action, bool exclusive = true)
    {
        if (closing || (exclusive && busy)) return;
        if (exclusive)
        {
            busy = true;
            root.IsHitTestVisible = false;
            play.IsEnabled = false;
        }
        try { await action(); }
        catch (Exception failure) { message = status.Text = failure.Message; }
        finally
        {
            if (exclusive && !closing)
            {
                busy = false;
                root.IsHitTestVisible = true;
                play.IsEnabled = audio != null;
                if (editPending) edits.Start();
            }
        }
    }

    private Button Button(string text, Func<Task> action)
    {
        var button = new Button { Content = text, Padding = new Thickness(8, 3, 8, 3) };
        button.Click += async (_, _) => await RunAsync(action);
        return button;
    }

    private ToggleButton Power(JsonObject station, string name)
    {
        var button = new ToggleButton { Content = "On", IsChecked = station["enabled"]!.GetValue<bool>(), Padding = new Thickness(5, 1, 5, 1) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, name);
        button.Click += (_, _) => { station["enabled"] = button.IsChecked == true; Changed(); };
        return button;
    }

    private ComboBox Mode(JsonObject station, string? header = null)
    {
        var box = new ComboBox { Header = header, ItemsSource = modes, SelectedItem = station["mode"]!.GetValue<string>(),
            HorizontalAlignment = HorizontalAlignment.Stretch, MinWidth = 0 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, "Modulation");
        box.SelectionChanged += (_, _) =>
        {
            if (box.SelectedItem is string value) { station["mode"] = value; Changed(); }
        };
        return box;
    }

    private NumberBox Frequency(JsonObject station, string key) => Number("Frequency · MHz", station, key, 1.8, 3000, 0.001, 1e6);

    private NumberBox Number(string caption, JsonObject station, string key, double min, double max, double step, double scale = 1)
    {
        var box = new NumberBox
        {
            Header = caption, Minimum = min, Maximum = max, SmallChange = step, LargeChange = step * 10,
            Value = (station[key]?.GetValue<double>() ?? min * scale) / scale, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Compact,
            HorizontalAlignment = HorizontalAlignment.Stretch, MinWidth = 0,
            NumberFormatter = new DecimalFormatter { FractionDigits = scale > 1 ? 3 : 2, IntegerDigits = 1 }
        };
        box.ValueChanged += (_, args) =>
        {
            if (double.IsFinite(args.NewValue))
            {
                station[key] = Math.Clamp(args.NewValue, min, max) * scale;
                Changed();
            }
        };
        return box;
    }

    private static StackPanel Horizontal(double spacing = 8) => new() { Orientation = Orientation.Horizontal, Spacing = spacing };
    private static SolidColorBrush Brush(Color color) => new(color);
    private static TextBlock Text(string text, double size, Color? foreground = null)
        => new() { Text = text, FontSize = size, Foreground = Brush(foreground ?? Ink), VerticalAlignment = VerticalAlignment.Center };
    private static Border Card(UIElement content, double width = double.NaN) => new()
    {
        Child = content, Width = width, Padding = new Thickness(10), CornerRadius = new CornerRadius(6),
        Background = Brush(Surface), BorderBrush = Brush(Edge), BorderThickness = new Thickness(1)
    };
}
