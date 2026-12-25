using System.Windows.Threading;

namespace VWallpaper;

/// <summary>Keeps the video of every display in step with the settings, the virtual desktop in use,
/// the rotation and whatever covers the desktop. Windows doesn't announce most of that, so it looks twice a second.</summary>
public sealed class DesktopController
{
    sealed class Screen
    {
        public Native.RECT Bounds;
        public Wallpaper? Look;
        public VideoLayer? Current, Next;
        public string? VideoId;
        public bool Paused;
        public (string Url, DateTime At) Failure;

        public void Close() { Next?.Close(); Current?.Close(); Next = Current = null; VideoId = null; }
    }

    static readonly TimeSpan Fade = TimeSpan.FromSeconds(2), DesktopFade = TimeSpan.FromSeconds(0.4), RetryAfter = TimeSpan.FromSeconds(30);

    readonly AppModel model;
    readonly DispatcherTimer timer;
    readonly Dictionary<string, Screen> screens = [];
    readonly Dictionary<string, Rotation> rotations = [];
    HashSet<string> covered = [];
    bool refreshing;

    /// <summary>The session is locked or the display is off.</summary>
    public bool Unseen { get; set; }

    public DesktopController(AppModel model)
    {
        this.model = model;
        model.SettingsChanged += Refresh;
        timer = new DispatcherTimer(TimeSpan.FromMilliseconds(500), DispatcherPriority.Normal, (_, _) => Refresh(), Dispatcher.CurrentDispatcher);
        Refresh();
    }

    public void Stop()
    {
        timer.Stop();
        foreach (var screen in screens.Values) screen.Close();
        screens.Clear();
        Native.RepaintDesktop();
    }

    public void Next(string? display)
    {
        foreach (var id in display == null ? model.Displays.Select(d => d.Id).ToArray() : [display])
            if (rotations.TryGetValue(Key(id), out var rotation) && rotation.Count > 1) rotation.Advance(DateTime.UtcNow);
        Refresh();
    }

    string Key(string display) => $"{display}|{model.Config(display).Slot(model.Desktop)}";

    public void Refresh()
    {
        if (refreshing) return;
        refreshing = true;
        try { Update(); }
        finally { refreshing = false; }
    }

    void Update()
    {
        var desktop = Native.CurrentDesktop();
        var switched = desktop != model.Desktop;
        // The only desktop got an id: its rotation goes on where it was. The model does the same with its wallpaper.
        if (desktop != Native.OnlyDesktop)
            foreach (var key in rotations.Keys.Where(k => k.EndsWith("|" + Native.OnlyDesktop)).ToArray())
                if (rotations.Remove(key, out var rotation)) rotations[key[..^Native.OnlyDesktop.Length] + (Native.FirstDesktop() ?? desktop)] = rotation;
        model.Observe(Native.Displays(), desktop, Reason());

        covered = screens.Count == 0 ? [] : Native.Covered(model.Displays);
        foreach (var display in model.Displays)
        {
            var config = model.Config(display.Id);
            var video = config.For(desktop) is { } wallpaper ? Choose(display.Id, wallpaper) : null;
            if (video == null)
            {
                if (screens.Remove(display.Id, out var old)) { old.Close(); Native.RepaintDesktop(); }
                model.Show(display.Id, null);
                continue;
            }
            if (!screens.TryGetValue(display.Id, out var screen)) screens[display.Id] = screen = new Screen();
            Update(screen, display, video, config.For(desktop)!, switched ? DesktopFade : Fade);
        }
        foreach (var id in screens.Keys.Except(model.Displays.Select(d => d.Id)).ToArray())
        {
            screens[id].Close();
            screens.Remove(id);
        }
    }

    PauseReason Reason()
    {
        if (model.PausedByUser) return PauseReason.User;
        var (battery, saver) = Native.Power();
        return model.State.PauseOnBattery && battery ? PauseReason.Battery : model.State.PauseInSaver && saver ? PauseReason.Saver : PauseReason.None;
    }

    Video? Choose(string display, Wallpaper wallpaper)
    {
        var videos = model.VideosOf(wallpaper.Source);
        if (!wallpaper.Source.Rotates) return videos.FirstOrDefault();
        // Downloaded videos rotate and the rest join as they arrive. With none yet, stream them.
        var ready = videos.Where(model.IsAvailable).ToList();
        var ids = (ready.Count > 0 ? ready : videos).Select(v => v.Id).ToList();
        if (ids.Count == 0) return null;
        var group = wallpaper.Source.Kind == SourceKind.Collection ? wallpaper.Source.Ids[0] : "videos";
        var key = Key(display);
        var now = DateTime.UtcNow;
        if (rotations.TryGetValue(key, out var rotation) && rotation.Group == group) rotation.Update(ids, wallpaper.Shuffle);
        else rotations[key] = rotation = new Rotation(group, ids, wallpaper.Shuffle, model.NowShowing.GetValueOrDefault(display), now);
        if (now - rotation.ChangedAt >= TimeSpan.FromMinutes(wallpaper.Minutes)) rotation.Advance(now);
        return model.Video(rotation.Current);
    }

    void Update(Screen screen, Display display, Video video, Wallpaper look, TimeSpan fade)
    {
        // Explorer restarted, or the display changed: start again.
        if (screen.Bounds != display.Bounds || screen.Current is { Alive: false } || screen.Next is { Alive: false })
        {
            screen.Close();
            screen.Bounds = display.Bounds;
        }
        var paused = Unseen || model.Pause != PauseReason.None || covered.Contains(display.Id);
        if (paused != screen.Paused)
        {
            screen.Paused = paused;
            screen.Current?.Pause(paused);
            screen.Next?.Pause(paused);
            Log.Write($"{display.Name} {(paused ? "paused" : "playing")}");
        }
        if (look != screen.Look)
        {
            screen.Look = look;
            screen.Current?.Apply(look);
            screen.Next?.Apply(look);
        }

        // A streamed video that has finished downloading keeps playing from the network until the next change.
        if (video.Id == screen.VideoId && (screen.Next ?? screen.Current) != null) return;
        var url = model.PlaybackUrl(video);
        if (screen.Failure.Url == url && DateTime.UtcNow - screen.Failure.At < RetryAfter) return;
        screen.Next?.Close();
        screen.Next = null;
        try
        {
            var layer = new VideoLayer(url, display.Bounds, look, paused);
            screen.Next = layer;
            screen.VideoId = video.Id;
            layer.PictureReady += () =>
            {
                Log.Write($"{display.Name} shows {video.Id}{(url.StartsWith("http") ? " (streaming)" : "")}");
                model.Show(display.Id, video.Id);
                layer.FadeIn(screen.Paused ? TimeSpan.Zero : fade, () =>
                {
                    screen.Current?.Close();
                    screen.Current = layer;
                    screen.Next = null;
                });
            };
            layer.Failed += error =>
            {
                Log.Write($"{video.Id} failed: {error}");
                Fail();
                layer.Close();
                if (screen.Next == layer) screen.Next = null;
                if (screen.Current == layer) screen.Current = null;
            };
        }
        catch (Exception e) when (e is InvalidOperationException or DllNotFoundException)
        {
            Log.Write($"{video.Id} failed: {e.Message}");
            Fail();
        }
        void Fail() { screen.Failure = (url, DateTime.UtcNow); screen.VideoId = null; }
    }
}
