using System.Diagnostics;
using System.Windows.Threading;

namespace VWallpaper;

/// <summary>A window behind the desktop icons that plays one video. Changing video means a new
/// layer on top of the old one, which fades in as soon as it has a picture.</summary>
public sealed class VideoLayer
{
    readonly Dispatcher ui = Dispatcher.CurrentDispatcher;
    readonly nint window;
    readonly Mpv player;
    DispatcherTimer? fade;
    bool closing;

    public string Url { get; }
    public bool HasPicture { get; private set; }
    public bool Opaque { get; private set; }
    public bool Alive => Native.IsWindow(window);
    public event Action? PictureReady;
    public event Action<string>? Failed;

    public VideoLayer(string url, Native.RECT bounds, Wallpaper look, bool paused)
    {
        Url = url;
        var (parent, below) = Behind();
        var area = bounds;
        Native.MapWindowPoints(0, parent, ref area, 2);
        // Layered, not activable; a disabled child. "Static" is a class every process has.
        window = Native.CreateWindowExW(0x08080000, "Static", null, 0x5E000000, area.Left, area.Top, area.Width, area.Height, parent, 0, 0, 0);
        if (window == 0) throw new InvalidOperationException("The desktop window could not be created");
        Native.SetLayeredWindowAttributes(window, 0, 0, 2);
        Native.SetWindowPos(window, below, area.Left, area.Top, area.Width, area.Height, 0x10);
        try
        {
            player = new Mpv(url, [("wid", window.ToString()), ("vo", "gpu,gpu-next"), ("gpu-api", "d3d11"), ("d3d11-flip", "no"), ("profile", "fast"),
                ("hwdec", "auto-safe"), ("loop-file", "inf"), ("pause", paused ? "yes" : "no"), ("stop-screensaver", "no"),
                ("osd-level", "0"), ("osc", "no"), ("input-default-bindings", "no"), ("input-vo-keyboard", "no"), ("input-cursor", "no"), ("cursor-autohide", "no"),
                ("demuxer-max-bytes", "64MiB"), ("demuxer-max-back-bytes", "64MiB"), .. Look(look)]);
        }
        catch { Native.DestroyWindow(window); throw; }
        player.Started += () => ui.BeginInvoke(() => { if (HasPicture || closing) return; HasPicture = true; PictureReady?.Invoke(); });
        player.Ended += error => { if (error != null) ui.BeginInvoke(() => { if (!closing) Failed?.Invoke(error); }); };
        // The window goes last: mpv draws in a child of it until it has closed.
        player.Closed += () => ui.BeginInvoke(() => Native.DestroyWindow(window));
    }

    static (string, string)[] Look(Wallpaper w) =>
    [
        ("panscan", w.Fit == FitMode.Fill ? "1.0" : "0.0"), ("keepaspect", w.Fit == FitMode.Stretch ? "no" : "yes"),
        ("video-unscaled", w.Fit == FitMode.Center ? "yes" : "no"), ("background", "color"), ("background-color", w.Color),
    ];

    public void Apply(Wallpaper look) { foreach (var (name, value) in Look(look)) player.Set(name, value); }
    public void Pause(bool paused) => player.Set("pause", paused ? "yes" : "no");

    public void FadeIn(TimeSpan duration, Action done)
    {
        var clock = Stopwatch.StartNew();
        fade = new DispatcherTimer(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(16) };
        fade.Tick += (_, _) => Step();
        fade.Start();
        Step();
        void Step()
        {
            var x = duration <= TimeSpan.Zero ? 1 : Math.Min(1, clock.Elapsed / duration);
            Native.SetLayeredWindowAttributes(window, 0, (byte)Math.Round(255 * x * x * (3 - 2 * x)), 2);
            if (x < 1 || Opaque) return;
            Opaque = true;
            fade!.Stop();
            done();
        }
    }

    public void Close()
    {
        if (closing) return;
        closing = true;
        fade?.Stop();
        Native.SetLayeredWindowAttributes(window, 0, 0, 2);
        player.Close();
    }

    /// <summary>The window to live in, and the one to stay just under, so the icons remain on top.</summary>
    static (nint Parent, nint Below) Behind()
    {
        var progman = Native.FindWindowW("Progman", null);
        if (progman == 0) throw new InvalidOperationException("Explorer is not running");
        // Asks Explorer to split the desktop into icons and wallpaper, as it does for its own fades.
        Native.SendMessageTimeoutW(progman, 0x052C, 0xD, 1, 0, 1000, out _);
        // Windows 11 24H2 and later: icons and wallpaper are both inside Progman, composed without a bitmap of its own.
        if ((Native.GetWindowLongPtrW(progman, -20) & 0x00200000) != 0 && Native.FindWindowExW(progman, 0, "SHELLDLL_DefView", null) is not 0 and var icons)
            return (progman, icons);
        nint wallpaper = 0;
        Native.EnumWindows((window, _) =>
        {
            if (Native.FindWindowExW(window, 0, "SHELLDLL_DefView", null) != 0) wallpaper = Native.FindWindowExW(0, window, "WorkerW", null);
            return wallpaper == 0;
        }, 0);
        if (wallpaper != 0) return (wallpaper, 0);
        return (progman, Native.FindWindowExW(progman, 0, "SHELLDLL_DefView", null));
    }
}
