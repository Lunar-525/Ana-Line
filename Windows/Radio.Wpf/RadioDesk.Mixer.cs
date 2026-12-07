using System.Text.Json.Nodes;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;

namespace AnaLine.Radio;

internal sealed partial class RadioDesk
{
    private static readonly uint[] StationColors =
    [
        0x53ddbf, 0x00ffff, 0xff9500, 0x00c7be, 0xff2d55, 0xffcc00, 0x7aadff, 0xc7eb73,
        0xff7361, 0xad85ff, 0x40e0b8, 0xffb847, 0xf26bc7, 0x73d9fa, 0xd9c77a, 0x9ef29e
    ];
    private static readonly uint[] JamColors =
    [
        0xff4757, 0xff7a33, 0xfa389e, 0xff5c38, 0xeb3d70, 0xff8f47, 0xf547bd, 0xff383d
    ];
    private static readonly string[] JamKinds =
        ["CW Tone", "Band Noise", "Sweep Chirp", "Pulse / Radar", "Comb Spurs", "Impulse Arc"];
    private static readonly string[] RackViews = ["16 TX", "TX 1–8", "On Air", "JAM"];
    private readonly Button?[] leds = new Button?[24];
    private readonly Border?[] txStripes = new Border?[16];
    private readonly Dictionary<string, FrameworkElement> jamCards = new(StringComparer.OrdinalIgnoreCase);
    private TextBlock? mixerCount;
    private string rackView = RackViews[0];
    private ScrollViewer? rackScroll;
    private Window? scenePanel;

    private static Brush ChannelBrush(uint color) =>
        TransmitSpectrum.Frozen((byte)(color >> 16), (byte)(color >> 8), (byte)color);

    private static JsonArray Interferers(RadioSession current) => current.Settings["interferers"]!.AsArray();
    private bool OnAir(JsonNode node, HashSet<string> soloed) =>
        soloed.Count == 0 ? node["enabled"]?.GetValue<bool>() == true : soloed.Contains(Id(node));

    private void UpdateMixer()
    {
        var current = session!;
        double offset = rackScroll?.HorizontalOffset ?? 0;
        var header = Horizontal();
        mixerCount = Text("", 11, Ink);
        mixerCount.Width = 137;
        header.Children.Add(mixerCount);
        foreach (var view in RackViews)
        {
            var filter = new ToggleButton { Content = view, IsChecked = view == rackView, Margin = new Thickness(0, 0, 2, 0) };
            filter.Click += (_, _) => { rackView = view; UpdateMixer(); rackScroll?.ScrollToHorizontalOffset(0); };
            header.Children.Add(filter);
        }
        var overview = Horizontal();
        overview.Margin = new Thickness(8, 1, 7, 1);
        var jams = Interferers(current);
        for (int i = 0; i < leds.Length; i++)
        {
            int index = i;
            if (i == 16) overview.Children.Add(new Border { Width = 1, Background = Edge, Margin = new Thickness(4, 2, 5, 2) });
            string name = i < 16 ? $"CH {i + 1:00}" : $"JAM {i - 15}";
            var led = leds[i] = new Button { Width = 9, Height = 16, Padding = new Thickness(0), Margin = new Thickness(1, 0, 0, 0), ToolTip = name };
            AutomationProperties.SetName(led, $"Jump to {name}");
            led.Click += (_, _) =>
            {
                if (index < 16)
                {
                    if (txCards[index] == null) { rackView = RackViews[0]; UpdateMixer(); }
                    txCards[index]?.BringIntoView();
                }
                else if (index - 16 < jams.Count)
                {
                    string id = Id(jams[index - 16]!);
                    if (!jamCards.ContainsKey(id)) { rackView = RackViews[3]; UpdateMixer(); }
                    if (jamCards.TryGetValue(id, out var child)) child.BringIntoView();
                }
            };
            overview.Children.Add(led);
        }
        header.Children.Add(overview);
        var add = ActionMenu("+ JAM", JamKinds.Select(kind => (kind, (Action)(() => AddJam(kind)))));
        add.IsEnabled = jams.Count < 8 && CanEditEnvironment;
        header.Children.Add(add);
        mixerHeader.Content = Frame(header, new Thickness(5, 1, 5, 1));

        var rack = Horizontal();
        rack.Height = 254;
        rack.Margin = new Thickness(3);
        Array.Clear(txCards);
        Array.Clear(txStripes);
        Array.Clear(txSpectra);
        Array.Clear(sourceLabels);
        jamCards.Clear();
        var soloed = current.Soloed;
        for (int i = 0; i < current.Transmitters.Count; i++)
        {
            var tx = current.Transmitters[i]!.AsObject();
            bool show = rackView switch
            {
                "TX 1–8" => i < 8,
                "On Air" => tx["enabled"]!.GetValue<bool>() || soloed.Contains(Id(tx)),
                "JAM" => false,
                _ => true
            };
            if (show) rack.Children.Add(txCards[i] = BuildTransmitter(current, tx, i));
        }
        for (int i = 0; i < jams.Count; i++)
        {
            var jam = jams[i]!.AsObject();
            if (rackView == "On Air" && jam["enabled"]?.GetValue<bool>() != true) continue;
            var card = BuildJammer(jam, i);
            card.IsEnabled = CanEditEnvironment;
            jamCards[Id(jam)] = card;
            rack.Children.Add(card);
        }
        if (jams.Count < 8 && CanEditEnvironment)
        {
            var addCard = ActionMenu("+ Add JAM", JamKinds.Select(kind => (kind, (Action)(() => AddJam(kind)))));
            addCard.Width = 72;
            addCard.Margin = new Thickness(2, 0, 0, 0);
            rack.Children.Add(addCard);
        }
        var scroll = rackScroll = new ScrollViewer
        {
            Content = rack, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, Height = 270,
            CanContentScroll = false, PanningMode = PanningMode.HorizontalOnly
        };
        scroll.Loaded += (_, _) => scroll.ScrollToHorizontalOffset(offset);
        mixer.Content = Frame(scroll, new Thickness(0));
        UpdateMixerIndicators();
    }

    private FrameworkElement BuildTransmitter(RadioSession current, JsonObject tx, int index)
    {
        string id = Id(tx);
        var color = ChannelBrush(StationColors[index]);
        var stack = new StackPanel();
        var led = txStripes[index] = new Border { Height = 3, Background = color, Margin = new Thickness(0, 0, 0, 3) };
        stack.Children.Add(led);
        var header = new DockPanel { Margin = new Thickness(0, 0, 0, 3) };
        var power = Power(tx, $"TX {index + 1} Power");
        power.FontSize = 9;
        power.Padding = new Thickness(3, 0, 3, 0);
        header.Children.Add(Docked(power, Dock.Right));
        var solo = new ToggleButton { Content = "S", IsChecked = current.Soloed.Contains(id), FontSize = 9, Padding = new Thickness(4, 0, 4, 0) };
        AutomationProperties.SetName(solo, $"TX {index + 1} Solo");
        solo.Click += (_, _) =>
        {
            var ids = current.Soloed;
            if (solo.IsChecked == true) ids.Add(id); else ids.Remove(id);
            current.SetSoloed(ids);
            Changed();
        };
        header.Children.Add(Docked(solo, Dock.Right));
        var antenna = new Button { Content = "ANT", FontSize = 8, Padding = new Thickness(2, 0, 2, 0) };
        antenna.Click += (_, _) => EditAntenna(tx, $"CH {index + 1:00}");
        header.Children.Add(Docked(antenna, Dock.Right));
        header.Children.Add(Text(room == null ? $"CH{index + 1:00}" : OwnerLabel(id), 10, color));
        stack.Children.Add(header);
        var mode = Mode(tx);
        mode.Margin = new Thickness(0, 0, 0, 3);
        stack.Children.Add(mode);
        var frequency = Number(tx, "carrierHz", 1.8, 3000, 1e6, 4, "Carrier MHz");
        stack.Children.Add(frequency);
        var fine = Vernier(tx, "carrierHz", frequency, 500);
        stack.Children.Add(fine);

        var profile = new DockPanel { Height = 118, Margin = new Thickness(0, 2, 0, 3) };
        var value = Text($"{tx["powerDB"]!.GetValue<double>():F0}", 9, color);
        var faderStack = new DockPanel { Width = 30, Margin = new Thickness(0, 0, 3, 0) };
        faderStack.Children.Add(Docked(value, Dock.Bottom));
        var drive = new Slider
        {
            Orientation = Orientation.Vertical, Minimum = -60, Maximum = 12,
            Value = tx["powerDB"]!.GetValue<double>(), SmallChange = 1, LargeChange = 6,
            ToolTip = "RF drive −60 … +12 dB"
        };
        AutomationProperties.SetName(drive, $"TX {index + 1} RF drive");
        drive.ValueChanged += (_, args) =>
        {
            tx["powerDB"] = args.NewValue;
            value.Text = args.NewValue.ToString("F0", Invariant);
            Changed();
        };
        faderStack.Children.Add(drive);
        profile.Children.Add(Docked(faderStack, Dock.Left));
        var spectrum = txSpectra[index] = new TransmitSpectrum(color);
        profile.Children.Add(spectrum);
        stack.Children.Add(profile);

        var label = sourceLabels[index] = Text(SourceTitle(id), 10, Muted);
        var source = new Button { Content = label, HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new Thickness(3, 0, 3, 0) };
        source.Click += (_, _) =>
        {
            selectedTX = index;
            ShowPanel($"CH {index + 1:00} · Source & parameters", BuildInspector(current), 735);
        };
        stack.Children.Add(source);
        var card = Frame(stack, new Thickness(4));
        card.Width = 102;
        bool editable = CanEditTx(id);
        foreach (var control in new Control[] { power, solo, antenna, mode, frequency, drive, source }) control.IsEnabled = editable;
        fine.IsEnabled = editable;
        if (room != null) solo.IsEnabled = false;
        if (!editable) card.ToolTip = OwnerLabel(id) + " · Remote transmitter";
        card.Height = 254;
        card.Margin = new Thickness(0, 0, 4, 0);
        return card;
    }

    private FrameworkElement BuildJammer(JsonObject jam, int index)
    {
        var stack = new StackPanel();
        var color = ChannelBrush(JamColors[index]);
        stack.Children.Add(new Border { Height = 3, Background = color, Margin = new Thickness(0, 0, 0, 3) });
        var header = new DockPanel();
        header.Children.Add(Docked(Power(jam, $"JAM {index + 1} Power"), Dock.Right));
        header.Children.Add(Text($"JAM {index + 1}", 11, color));
        stack.Children.Add(header);
        stack.Children.Add(Choice(JamKinds, jam["kind"]!.GetValue<string>(), kind =>
        { jam["kind"] = kind; Changed(); }));
        var frequency = Number(jam, "carrierHz", 1.8, 3000, 1e6, 4, "Interferer MHz");
        stack.Children.Add(frequency);
        stack.Children.Add(Vernier(jam, "carrierHz", frequency, 500));
        Add("Drive · dB", "powerDB", -60, 24, 1);
        Add("Bandwidth · kHz", "bandwidthHz", 1, 600, 1000);
        Add("Rate · Hz", "rateHz", 0.2, 80, 1);
        var remove = new Button { Content = "Remove JAM", Margin = new Thickness(0, 5, 0, 0) };
        remove.Click += (_, _) =>
        {
            // A jammer is part of the editable RF scene, not a media file.
            Interferers(session!).Remove(jam);
            Changed();
            UpdateMixer();
        };
        stack.Children.Add(remove);
        var card = Frame(stack, new Thickness(4));
        card.Width = 102;
        card.Height = 254;
        card.Margin = new Thickness(0, 0, 4, 0);
        return card;

        void Add(string label, string key, double min, double max, double scale)
        {
            stack.Children.Add(Text(label, 9, Muted));
            stack.Children.Add(Number(jam, key, min, max, scale, 1, label));
        }
    }

    private void AddJam(string kind)
    {
        var jams = Interferers(session!);
        if (jams.Count == 8 || jammerTemplate == null) return;
        var jam = jammerTemplate.DeepClone().AsObject();
        string id = Guid.NewGuid().ToString();
        jam["id"] = id;
        jam["kind"] = kind;
        jam["carrierHz"] = session!.Receivers.Count > 0
            ? session.Receivers[observedRX]!["tuningHz"]!.GetValue<double>() : 100e6;
        jams.Add(jam);
        if (rackView == "On Air" && jam["enabled"]?.GetValue<bool>() != true) rackView = RackViews[3];
        Changed();
        UpdateMixer();
        _ = Dispatcher.InvokeAsync(() => { if (jamCards.TryGetValue(id, out var child)) child.BringIntoView(); });
    }

    private void UpdateMixerIndicators()
    {
        if (session == null || mixerCount == null) return;
        var soloed = session.Soloed;
        var jams = Interferers(session);
        for (int i = 0; i < 16; i++)
        {
            var tx = i < session.Transmitters.Count ? session.Transmitters[i] : null;
            Brush on = ChannelBrush(StationColors[i]);
            Brush effective = tx == null ? Panel : soloed.Contains(Id(tx)) ? Amber : OnAir(tx, soloed) ? on : Panel;
            if (leds[i] is { } led) { led.Background = effective; led.IsEnabled = tx != null; }
            if (txStripes[i] != null) txStripes[i]!.Background = effective;
        }
        for (int i = 0; i < 8; i++)
        {
            if (leds[16 + i] is not { } led) continue;
            led.IsEnabled = i < jams.Count;
            led.Background = i < jams.Count && jams[i]!["enabled"]!.GetValue<bool>() ? ChannelBrush(JamColors[i]) : Panel;
        }
        mixerCount.Text = $"TX {session.Transmitters.Count(tx => OnAir(tx!, soloed))}/16 · JAM {jams.Count(jam => jam!["enabled"]!.GetValue<bool>())}/8";
    }

    private FrameworkElement Vernier(JsonObject station, string key, TextBox frequency, double step)
    {
        var line = Horizontal();
        line.Margin = new Thickness(0, 2, 0, 0);
        var down = new Button { Content = "−", Width = 20, Padding = new Thickness(0) };
        var up = new Button { Content = "+", Width = 20, Padding = new Thickness(0) };
        down.Click += (_, _) => SetFrequency(station, key, frequency, station[key]!.GetValue<double>() - step);
        up.Click += (_, _) => SetFrequency(station, key, frequency, station[key]!.GetValue<double>() + step);
        line.Children.Add(down);
        line.Children.Add(up);
        line.Children.Add(Text(step == 500 ? " 500 Hz" : " 100 Hz", 9, Muted));
        return line;
    }

    private void SetFrequency(JsonObject station, string key, TextBox field, double hz)
    {
        station[key] = Math.Clamp(hz, 1.8e6, 3e9);
        field.Text = FormatFrequency(station, key);
        Changed();
    }

    private static Button ActionMenu(string initial, IEnumerable<(string label, Action run)> commands)
    {
        var button = new Button { Content = initial, Padding = new Thickness(5, 1, 5, 1) };
        var menu = new ContextMenu { Placement = PlacementMode.Bottom, PlacementTarget = button };
        foreach (var (label, run) in commands)
        {
            var item = new MenuItem { Header = label, Foreground = Ink };
            item.Click += (_, _) => run();
            menu.Items.Add(item);
        }
        button.ContextMenu = menu;
        button.Click += (_, _) => menu.IsOpen = true;
        return button;
    }

    private void ShowPanel(string label, UIElement content, double width)
    {
        scenePanel?.Close();
        var panel = new Window
        {
            Owner = this, Title = label, Background = Backdrop, Foreground = Ink, Content = content,
            Width = width, SizeToContent = SizeToContent.Height, WindowStyle = WindowStyle.ToolWindow,
            ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false, WindowStartupLocation = WindowStartupLocation.CenterOwner
        };
        scenePanel = panel;
        panel.Closed += (_, _) => { if (ReferenceEquals(scenePanel, panel)) scenePanel = null; };
        panel.Show();
    }

    private Window DialogOwner => scenePanel is { IsActive: true } panel ? panel : this;
}
