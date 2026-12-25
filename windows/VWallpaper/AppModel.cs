using System.Text.Json;
using Microsoft.VisualBasic.FileIO;

namespace VWallpaper;

/// <summary>Single source of truth: the library, the settings of each display and what each one shows.
/// Only used from the interface thread.</summary>
public sealed class AppModel
{
    public const string All = "all", Selected = "selected", Favorites = "favorites";
    public static readonly string[] Extensions = [".mp4", ".mov", ".m4v", ".webm", ".mkv", ".avi", ".wmv"];

    public State State { get; }
    public IReadOnlyList<Collection> Collections { get; private set; } = [];
    public IReadOnlyList<Video> AllVideos { get; private set; } = [];
    public IReadOnlyList<Display> Displays { get; private set; } = [];
    public string Desktop { get; private set; } = "default";
    public PauseReason Pause { get; private set; }
    public Dictionary<string, string> NowShowing { get; } = [];
    public HashSet<string> Downloading { get; } = [];
    public string? SelectedDisplay { get; set; }
    public bool PausedByUser { get; private set; }
    public bool CatalogFailed { get; private set; }
    public int Importing { get; private set; }

    /// <summary>The desktop has to be checked.</summary>
    public event Action? SettingsChanged;
    /// <summary>The window has something new to show.</summary>
    public event Action? Changed;
    public event Action<string>? Message;

    IReadOnlyList<Collection> catalog = [];
    readonly HashSet<string> available = [];
    readonly Dictionary<string, Task<bool>> downloads = [];

    public AppModel()
    {
        State = new State();
        try { State = State.Parse(File.ReadAllText(Folders.State)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        catch (JsonException e)
        {
            Log.Write($"state.json: {e.Message}");
            File.Copy(Folders.State, Folders.State + ".broken", true);
        }
        if (State.Collections.Count == 0) State.Collections.Add(NewCollection(L.T("My Videos")));
        Rebuild();
    }

    static UserCollection NewCollection(string name) => new() { Id = Guid.NewGuid().ToString(), Name = name };

    // Catalog

    public bool IsAvailable(Video video) => video.Remote == null || available.Contains(video.Id);
    public string PlaybackUrl(Video video) => IsAvailable(video) ? video.Path : video.Remote!.Url.AbsoluteUri;
    public List<Video> Missing(Collection collection) => [.. collection.Videos.Where(v => !IsAvailable(v))];

    public async Task LoadCatalog()
    {
        CatalogFailed = false;
        var loaded = await Catalog.Load();
        CatalogFailed = loaded.Count == 0;
        if (loaded.Count > 0)
        {
            catalog = loaded;
            var videos = loaded.SelectMany(c => c.Videos).ToList();
            available.Clear();
            available.UnionWith(videos.Where(v => File.Exists(v.Path)).Select(v => v.Id));
            Catalog.RemoveFilesNotIn(videos.Select(v => v.Path));
            Rebuild();
            _ = Download([.. Chosen().Concat(videos.Where(v => v.Remote!.AutoDownload)).Where(v => !IsAvailable(v)).Distinct()], false);
        }
        SettingsChanged?.Invoke();
        Changed?.Invoke();
    }

    IEnumerable<Video> Chosen() => State.Displays.Values
        .SelectMany(d => d.Desktops.Values.Append(d.Shared)).OfType<Wallpaper>().SelectMany(w => VideosOf(w.Source)).Distinct();

    /// <summary>One after another, with a single message at the end if any failed.</summary>
    public async Task Download(IReadOnlyList<Video> videos, bool report)
    {
        var failed = new List<Video>();
        foreach (var video in videos) if (!await Download(video)) failed.Add(video);
        if (!report || failed.Count == 0) return;
        Message?.Invoke(failed.Count == 1 ? L.T("{0} could not be downloaded. Check your internet connection.", failed[0].Name)
            : L.T("{0} videos could not be downloaded. Check your internet connection.", failed.Count));
    }

    Task<bool> Download(Video video)
    {
        if (IsAvailable(video)) return Task.FromResult(true);
        if (downloads.TryGetValue(video.Id, out var running)) return running;
        return downloads[video.Id] = Run();

        async Task<bool> Run()
        {
            Downloading.Add(video.Id);
            Changed?.Invoke();
            var succeeded = false;
            try
            {
                await Catalog.Download(video.Remote!, video.Path);
                available.Add(video.Id);
                succeeded = true;
            }
            catch (Exception e) when (e is HttpRequestException or IOException or OperationCanceledException or UnauthorizedAccessException)
            {
                Log.Write($"Download of {video.Id} failed: {e.Message}");
            }
            downloads.Remove(video.Id);
            Downloading.Remove(video.Id);
            SettingsChanged?.Invoke();
            Changed?.Invoke();
            return succeeded;
        }
    }

    List<Video> UnusedDownloads()
    {
        var chosen = Chosen().ToHashSet();
        return [.. AllVideos.Where(v => v.Remote is { AutoDownload: false } && IsAvailable(v) && !chosen.Contains(v))];
    }

    public long UnusedBytes => UnusedDownloads().Sum(v => v.Remote!.Size);

    /// <summary>They stay in the catalog and download again when chosen.</summary>
    public void RemoveUnusedDownloads()
    {
        foreach (var video in UnusedDownloads())
            try { File.Delete(video.Path); available.Remove(video.Id); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Write(e.Message); }
        Changed?.Invoke();
    }

    // Lookup

    public Display? ActiveDisplay => Displays.FirstOrDefault(d => d.Id == SelectedDisplay) ?? Displays.FirstOrDefault();
    public Wallpaper? ActiveWallpaper => ActiveDisplay is { } d ? Config(d.Id).For(Desktop) : null;
    public DisplayConfig Config(string display) => State.Displays.GetValueOrDefault(display) ?? new DisplayConfig();
    public Video? Video(string id) => AllVideos.FirstOrDefault(v => v.Id == id);

    public IReadOnlyList<Video> VideosOf(Source source) => source.Kind == SourceKind.Collection
        ? Find(source.Ids[0])?.Videos ?? []
        : source.Ids.Select(Video).OfType<Video>().ByName();

    public Collection? Find(string id) => id switch
    {
        All => new(All, L.T("All Videos"), true, AllVideos),
        Selected => new(Selected, L.T("Selected"), true, ActiveWallpaper is { } w ? VideosOf(w.Source) : []),
        Favorites => new(Favorites, L.T("Favorites"), true, [.. AllVideos.Where(v => State.Favorites.Contains(v.Id))]),
        _ => Collections.FirstOrDefault(c => c.Id == id),
    };

    public IEnumerable<Collection> UserCollections => Collections.Where(c => !c.IsBuiltIn);

    // What the desktop reports

    public void Observe(IReadOnlyList<Display> displays, string desktop, PauseReason pause)
    {
        if (desktop == Desktop && pause == Pause && displays.SequenceEqual(Displays)) return;
        if (desktop != Desktop) Log.Write($"on desktop {desktop}");
        (Displays, Desktop, Pause) = (displays, desktop, pause);
        if (desktop != Native.OnlyDesktop && State.Displays.Values.Count(c => c.NameDesktop(Native.OnlyDesktop, Native.FirstDesktop() ?? desktop)) > 0) Save();
        Changed?.Invoke();
    }

    public void Show(string display, string? video)
    {
        if (NowShowing.GetValueOrDefault(display) == video) return;
        if (video == null) NowShowing.Remove(display); else NowShowing[display] = video;
        Changed?.Invoke();
    }

    // Wallpaper

    public void SetPaused(bool paused)
    {
        PausedByUser = paused;
        SettingsChanged?.Invoke();
        Changed?.Invoke();
    }

    public void Assign(Source source)
    {
        if (ActiveDisplay is not { } display) return;
        Store(display.Id, (ActiveWallpaper ?? new Wallpaper(source)) with { Source = source });
        // It plays from the network meanwhile. The copy saves streaming it again next time.
        _ = Download([.. VideosOf(source).Where(v => !IsAvailable(v))], true);
    }

    /// <summary>Adds the video to the ones that rotate, or takes it out. The last one stays.</summary>
    public void Toggle(Video video)
    {
        var ids = ActiveWallpaper is { } w ? VideosOf(w.Source).Select(v => v.Id).ToList() : [];
        if (!ids.Remove(video.Id)) ids.Add(video.Id);
        else if (ids.Count == 0) return;
        Assign(Source.Of(ids));
    }

    public void Edit(Func<Wallpaper, Wallpaper> change)
    {
        if (ActiveDisplay is { } display && ActiveWallpaper is { } wallpaper) Store(display.Id, change(wallpaper));
    }

    void Store(string display, Wallpaper wallpaper)
    {
        var config = Config(display);
        if (config.AllDesktops) config.Shared = wallpaper;
        else
        {
            config.Desktops[Desktop] = wallpaper;
            // Desktops without their own choice fall back to the shared one.
            config.Shared ??= wallpaper;
        }
        State.Displays[display] = config;
        Save();
    }

    public void SetAllDesktops(bool on)
    {
        if (ActiveDisplay is not { } display) return;
        var config = Config(display.Id);
        if (config.AllDesktops == on) return;
        if (on)
        {
            config.Shared = config.For(Desktop);
            config.Desktops = [];
        }
        config.AllDesktops = on;
        State.Displays[display.Id] = config;
        Save();
    }

    public void RemoveWallpaper()
    {
        if (ActiveDisplay is not { } display) return;
        State.Displays[display.Id] = new DisplayConfig { AllDesktops = Config(display.Id).AllDesktops };
        Save();
    }

    public void UseOnAllDisplays()
    {
        if (ActiveWallpaper is not { } wallpaper) return;
        foreach (var display in Displays) State.Displays[display.Id] = new DisplayConfig { Shared = wallpaper };
        Save();
    }

    public void ToggleFavorite(Video video)
    {
        if (!State.Favorites.Remove(video.Id)) State.Favorites.Add(video.Id);
        Save();
    }

    // Library

    public string CreateCollection(string name)
    {
        var collection = NewCollection(name);
        State.Collections.Add(collection);
        Save();
        return collection.Id;
    }

    public void RenameCollection(string id, string name)
    {
        if (State.Collections.Find(c => c.Id == id) is not { } collection) return;
        collection.Name = name;
        Save();
    }

    public void DeleteCollection(string id)
    {
        if (State.Collections.Find(c => c.Id == id) is not { } collection) return;
        State.Collections.Remove(collection);
        if (State.Collections.Count == 0) State.Collections.Add(NewCollection(L.T("My Videos")));
        Save();
        foreach (var video in collection.Videos) _ = Recycle(video);
    }

    (UserCollection Collection, UserVideo Video)? Record(string id)
    {
        foreach (var c in State.Collections) if (c.Videos.Find(v => v.Id == id) is { } video) return (c, video);
        return null;
    }

    public void RenameVideo(string id, string name)
    {
        if (Record(id) is not { } found) return;
        found.Video.Name = name;
        Save();
    }

    public void MoveVideo(string id, string collection)
    {
        if (Record(id) is not { } found || State.Collections.Find(c => c.Id == collection) is not { } target || target == found.Collection) return;
        found.Collection.Videos.Remove(found.Video);
        target.Videos.Add(found.Video);
        Save();
    }

    public void DeleteVideo(string id)
    {
        if (Record(id) is not { } found) return;
        found.Collection.Videos.Remove(found.Video);
        Save();
        _ = Recycle(found.Video);
    }

    static string PathOf(UserVideo video) => Path.Combine(Folders.Videos, video.Id + video.Extension);

    /// <summary>The Recycle Bin gets the file under the name it has in the app.</summary>
    async Task Recycle(UserVideo video)
    {
        State.Favorites.Remove(video.Id);
        File.Delete(Thumbnails.PathOf(video.Id));
        // It may be on screen: give the player time to let go of it.
        for (var attempt = 0; attempt < 10; attempt++)
        {
            await Task.Delay(1000);
            try
            {
                var folder = Path.Combine(Folders.Videos, video.Id);
                Directory.CreateDirectory(folder);
                var named = Path.Combine(folder, string.Join("-", video.Name.Split(Path.GetInvalidFileNameChars())) + video.Extension);
                if (!File.Exists(named)) File.Move(PathOf(video), named);
                FileSystem.DeleteFile(named, UIOption.OnlyErrorDialogs, RecycleOption.SendToRecycleBin);
                Directory.Delete(folder);
                return;
            }
            catch (FileNotFoundException) { return; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or OperationCanceledException) { Log.Write($"Recycle: {e.Message}"); }
        }
    }

    /// <summary>Copies the videos into the library, so the originals can be moved or deleted.</summary>
    public async Task Import(IEnumerable<string> paths, string collectionId)
    {
        var files = paths.Where(p => Extensions.Contains(Path.GetExtension(p).ToLowerInvariant())).ToList();
        if (files.Count == 0) return;
        Importing += files.Count;
        Changed?.Invoke();
        var failed = new List<string>();
        var repeated = 0;
        foreach (var file in files)
        {
            var video = new UserVideo { Id = Guid.NewGuid().ToString(), Name = Path.GetFileNameWithoutExtension(file), Extension = Path.GetExtension(file).ToLowerInvariant() };
            var copy = PathOf(video);
            try
            {
                video.Sha256 = await Catalog.Hash(file);
                if (AllVideos.Any(v => string.Equals(v.Remote?.Sha256, video.Sha256, StringComparison.OrdinalIgnoreCase))
                    || State.Collections.Any(c => c.Videos.Any(v => v.Sha256 == video.Sha256))) repeated++;
                else
                {
                    Directory.CreateDirectory(Folders.Videos);
                    await Task.Run(() => File.Copy(file, copy));
                    // Also proves it can be played.
                    await Mpv.Thumbnail(copy, Thumbnails.PathOf(video.Id));
                    var target = State.Collections.Find(c => c.Id == collectionId) ?? State.Collections[0];
                    target.Videos.Add(video);
                    Save();
                }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException)
            {
                Log.Write($"Import of {file} failed: {e.Message}");
                try { File.Delete(copy); } catch (IOException) { }
                failed.Add(Path.GetFileName(file));
            }
            Importing--;
            Changed?.Invoke();
        }
        if (failed.Count > 0) Message?.Invoke(L.T("These files could not be imported: {0}", string.Join(", ", failed)));
        else if (repeated > 0) Message?.Invoke(L.T(repeated == 1 ? "That video was already in the library and was not added again." : "{0} videos were already in the library and were not added again.", repeated));
    }

    // Storage of the settings

    public void Save()
    {
        Rebuild();
        try { Folders.WriteAtomic(Folders.State, State.Serialize()); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Message?.Invoke(e.Message); }
        SettingsChanged?.Invoke();
        Changed?.Invoke();
    }

    void Rebuild()
    {
        Collections = [.. catalog, .. State.Collections.Select(c => new Collection(c.Id, c.Name, false, c.Videos.Select(v => new Video(v.Id, v.Name, PathOf(v))).ByName()))];
        AllVideos = Collections.SelectMany(c => c.Videos).ByName();
    }
}
