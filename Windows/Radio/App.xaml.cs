using Microsoft.UI.Xaml;

namespace AnaLine.Radio;

public partial class App : Application
{
    private RadioWindow? window;

    public App() => InitializeComponent();

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        window = new RadioWindow();
        window.Activate();
    }
}
