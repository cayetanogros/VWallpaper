using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace VWallpaper;

public enum FitMode { Fill, Fit, Stretch, Center }

public enum SourceKind { Video, Videos, Collection }

/// <summary>One video, several picked one by one, or a whole collection. The last two rotate.</summary>
public sealed record Source(SourceKind Kind, IReadOnlyList<string> Ids)
{
    public static Source Of(IReadOnlyList<string> ids) => new(ids.Count == 1 ? SourceKind.Video : SourceKind.Videos, ids);
    public static Source Collection(string id) => new(SourceKind.Collection, [id]);
    [JsonIgnore] public bool Rotates => Kind != SourceKind.Video;
}

public sealed record Wallpaper(Source Source)
{
    public const int MinMinutes = 1, MaxMinutes = 90;
    public FitMode Fit { get; init; } = FitMode.Fill;
    /// <summary>#RRGGBB, seen around the video with Fit and Center.</summary>
    public string Color { get; init; } = "#000000";
    public int Minutes { get; init; } = 10;
    public bool Shuffle { get; init; }
}

/// <summary>One wallpaper for every virtual desktop of a display, or one per desktop,
/// with <see cref="Shared"/> as the fallback for desktops that have none.</summary>
public sealed class DisplayConfig
{
    public bool AllDesktops { get; set; } = true;
    public Wallpaper? Shared { get; set; }
    public Dictionary<string, Wallpaper> Desktops { get; set; } = [];

    /// <summary>Moves the wallpaper of a desktop to its new id. Returns whether there was one.</summary>
    public bool NameDesktop(string old, string id)
    {
        if (!Desktops.Remove(old, out var wallpaper)) return false;
        Desktops.TryAdd(id, wallpaper);
        return true;
    }

    public string Slot(string desktop) => !AllDesktops && Desktops.ContainsKey(desktop) ? desktop : "all";
    public Wallpaper? For(string desktop) => Slot(desktop) == "all" ? Shared : Desktops[desktop];
}

public sealed record RemoteFile(Uri Url, Uri Thumbnail, long Size, string Sha256, bool AutoDownload);

/// <param name="Path">Local file. For catalog videos it only exists once downloaded.</param>
public sealed record Video(string Id, string Name, string Path, RemoteFile? Remote = null)
{
    /// <summary>Catalog videos can't be renamed, moved or deleted.</summary>
    public bool IsBuiltIn => Remote != null;
}

public sealed record Author(string Name, string Url);

public sealed record Collection(string Id, string Name, bool IsBuiltIn, IReadOnlyList<Video> Videos, Author? Author = null);

public sealed record Display(string Id, string Name, Native.RECT Bounds, Native.RECT WorkArea);

public enum PauseReason { None, User, Battery, Saver }

public sealed class UserVideo
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public string Extension { get; set; } = ".mp4";
    public string Sha256 { get; set; } = "";
}

public sealed class UserCollection
{
    public string Id { get; set; } = "";
    public string Name { get; set; } = "";
    public List<UserVideo> Videos { get; set; } = [];
}

public sealed class State
{
    public List<UserCollection> Collections { get; set; } = [];
    public Dictionary<string, DisplayConfig> Displays { get; set; } = [];
    public HashSet<string> Favorites { get; set; } = [];
    public bool PauseOnBattery { get; set; }
    public bool PauseInSaver { get; set; }
    public bool TrayExplained { get; set; }

    static readonly JsonSerializerOptions Json = new() { WriteIndented = true, Converters = { new JsonStringEnumConverter() } };

    public static State Parse(string json) => JsonSerializer.Deserialize<State>(json, Json) ?? new();
    public string Serialize() => JsonSerializer.Serialize(this, Json);
}

public static class Folders
{
    public static readonly string Root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "VWallpaper");
    public static readonly string Videos = Path.Combine(Root, "Videos");
    public static readonly string Thumbnails = Path.Combine(Root, "Thumbnails");
    public static readonly string Catalog = Path.Combine(Root, "Catalog");
    public static readonly string CatalogCache = Path.Combine(Root, "catalog.json");
    public static readonly string State = Path.Combine(Root, "state.json");

    /// <summary>Writes next to the file and swaps, so a crash can't leave half of it.</summary>
    public static void WriteAtomic(string path, string text)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path + ".tmp", text);
        File.Move(path + ".tmp", path, true);
    }
}

public static class Sorting
{
    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)] static extern int StrCmpLogicalW(string a, string b);

    /// <summary>Like File Explorer: "Cine 2" goes before "Cine 10".</summary>
    public static List<Video> ByName(this IEnumerable<Video> videos) =>
        [.. videos.OrderBy(v => v.Name, Comparer<string>.Create(StrCmpLogicalW))];
}

/// <summary>%LOCALAPPDATA%\VWallpaper\log.txt, from the last start.</summary>
public static class Log
{
    static readonly Lock Gate = new();
    public static void Start() { try { Directory.CreateDirectory(Folders.Root); File.WriteAllText(LogPath, ""); } catch (IOException) { } }
    static string LogPath => Path.Combine(Folders.Root, "log.txt");
    public static void Write(string text)
    {
        lock (Gate) try { File.AppendAllText(LogPath, $"{DateTime.Now:HH:mm:ss.fff} {text}{Environment.NewLine}"); } catch (IOException) { }
    }
}
