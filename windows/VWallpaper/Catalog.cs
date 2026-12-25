using System.Globalization;
using System.Security.Cryptography;
using System.Text.Json;

namespace VWallpaper;

/// <summary>catalog.json, the same one the Mac app reads. Paths in it are relative to its address.</summary>
public static class Catalog
{
    public static readonly Uri Address = new("https://pub-55f30804d0534ca580201351afd2ca71.r2.dev/catalog.json");
    public static readonly HttpClient Http = new() { Timeout = Timeout.InfiniteTimeSpan };

    sealed record Manifest(int Version, List<Group> Collections);
    sealed record Group(string Id, Dictionary<string, string> Name, bool AutoDownload, Author? Author, List<Entry> Videos);
    sealed record Entry(string Name, string File, string Thumbnail, long Size, string Sha256, bool? AutoDownload);

    /// <summary>The published catalog, or the last copy fetched, so downloaded videos keep working offline.</summary>
    public static async Task<IReadOnlyList<Collection>> Load()
    {
        try
        {
            using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(20));
            var json = await Http.GetStringAsync(Address, limit.Token);
            var collections = Parse(json, Address);
            Folders.WriteAtomic(Folders.CatalogCache, json);
            return collections;
        }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException or JsonException or IOException)
        {
            Log.Write($"Catalog not fetched: {e.Message}");
        }
        try { return Parse(await File.ReadAllTextAsync(Folders.CatalogCache), Address); }
        catch (Exception e) when (e is IOException or JsonException) { return []; }
    }

    public static IReadOnlyList<Collection> Parse(string json, Uri address, string? language = null)
    {
        language ??= CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
        var manifest = JsonSerializer.Deserialize<Manifest>(json, JsonSerializerOptions.Web) ?? throw new JsonException("Empty catalog");
        return [.. manifest.Collections.Select(group =>
        {
            var title = group.Name.GetValueOrDefault(language) ?? group.Name.GetValueOrDefault("en") ?? group.Id;
            var videos = group.Videos.Select(entry =>
            {
                var url = new Uri(address, entry.File);
                // Named after the checksum, so a replaced video is downloaded again. The names come from
                // the network: take nothing but letters and digits to build the path.
                var local = Path.Combine(Folders.Catalog, Clean(group.Id), Clean(entry.Sha256)[..16] + "." + Clean(Path.GetExtension(url.LocalPath)));
                return new Video($"catalog:{group.Id}/{entry.File}", DisplayName(entry.Name, group.Id, title), local,
                    new RemoteFile(url, new Uri(address, entry.Thumbnail), entry.Size, entry.Sha256, entry.AutoDownload ?? group.AutoDownload));
            });
            return new Collection($"catalog:{group.Id}", title, true, videos.ByName(), group.Author);
        })];
    }

    static string Clean(string text) => string.Concat(text.Where(char.IsAsciiLetterOrDigit));

    /// <summary>"espacio-1" reads "Espacio 1" or "Space 1".</summary>
    static string DisplayName(string name, string group, string title) =>
        name.StartsWith(group + "-", StringComparison.Ordinal) && int.TryParse(name[(group.Length + 1)..], out var number) ? $"{title} {number}" : name;

    /// <summary>Downloads to a temporary file and moves it into place only if the checksum matches.</summary>
    public static async Task Download(RemoteFile remote, string destination)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
        var temporary = destination + ".part";
        try
        {
            await Fetch(remote.Url, temporary);
            if (!string.Equals(await Hash(temporary), remote.Sha256, StringComparison.OrdinalIgnoreCase)) throw new IOException("The checksum does not match");
            File.Move(temporary, destination, true);
        }
        finally { File.Delete(temporary); }
    }

    public static async Task Fetch(Uri url, string file)
    {
        using var response = await Http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead);
        response.EnsureSuccessStatusCode();
        await using var input = await response.Content.ReadAsStreamAsync();
        await using var output = File.Create(file);
        var buffer = new byte[1 << 17];
        while (true)
        {
            // A connection that stalls for a minute counts as failed.
            using var stall = new CancellationTokenSource(TimeSpan.FromMinutes(1));
            var count = await input.ReadAsync(buffer, stall.Token);
            if (count == 0) return;
            await output.WriteAsync(buffer.AsMemory(0, count));
        }
    }

    public static async Task<string> Hash(string file)
    {
        await using var stream = File.OpenRead(file);
        return Convert.ToHexStringLower(await SHA256.HashDataAsync(stream));
    }

    /// <summary>Deletes downloads the catalog no longer lists, such as replaced videos.</summary>
    public static void RemoveFilesNotIn(IEnumerable<string> keep)
    {
        if (!Directory.Exists(Folders.Catalog)) return;
        var kept = keep.ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach (var file in Directory.EnumerateFiles(Folders.Catalog, "*", SearchOption.AllDirectories))
            if (!kept.Contains(file)) try { File.Delete(file); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
