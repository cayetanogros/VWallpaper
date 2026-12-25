namespace VWallpaper;

/// <summary>The order in which the videos of a display take turns.</summary>
public sealed class Rotation
{
    public string Group { get; }
    public DateTime ChangedAt { get; private set; }
    public string Current => order[index];
    public int Count => order.Count;

    List<string> order;
    int index;
    bool shuffle;

    /// <param name="ids">In alphabetical order.</param>
    /// <param name="onScreen">Where to start, if it is one of them.</param>
    public Rotation(string group, IReadOnlyList<string> ids, bool shuffle, string? onScreen, DateTime now)
    {
        Group = group;
        this.shuffle = shuffle;
        order = Arrange(ids);
        index = onScreen == null ? 0 : Math.Max(0, order.IndexOf(onScreen));
        ChangedAt = now;
    }

    /// <summary>Keeps the video on screen when the order or the videos change.</summary>
    public void Update(IReadOnlyList<string> ids, bool shuffle)
    {
        if (shuffle == this.shuffle && ids.ToHashSet().SetEquals(order)) return;
        var current = Current;
        this.shuffle = shuffle;
        order = Arrange(ids);
        index = Math.Max(0, order.IndexOf(current));
    }

    public void Advance(DateTime now)
    {
        if (++index >= order.Count)
        {
            index = 0;
            if (shuffle && order.Count > 1)
            {
                // Reshuffle without showing the same video twice in a row.
                var last = order[^1];
                do order = Arrange(order); while (order[0] == last);
            }
        }
        ChangedAt = now;
    }

    List<string> Arrange(IReadOnlyList<string> ids)
    {
        var copy = ids.ToArray();
        if (shuffle) Random.Shared.Shuffle(copy);
        return [.. copy];
    }
}
