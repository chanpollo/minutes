namespace Minutes.Core;

public static class MeetingMemory
{
    // Each meeting owns just one generated file. Leave personal notes alone.
    public static void Save(string summary, string id, string destination)
    {
        if (destination.Length == 0 || !Guid.TryParseExact(id, "D", out var uuid) ||
            Path.GetFileName(summary) != "summary.md" || Path.GetDirectoryName(summary) is not { } folder ||
            Workspace.ReadMeta(folder) is not { EndedAt: not null } meta || meta.Id != id ||
            meta.Confidential == true || meta.SentAnyway == true) return;
        var key = uuid.ToString("D").ToUpperInvariant();
        var file = Path.Combine(Root(destination), $"Minutes-{key}.md");
        var marker = $"<!-- Minutes {key} -->\n";
        if (File.Exists(file) && !Read(file).StartsWith(marker, StringComparison.Ordinal))
            throw new IOException("This file belongs to another application.");
        var text = Read(summary);
        if (string.IsNullOrWhiteSpace(text)) throw new IOException("Empty summary.");
        JsonFiles.AtomicWrite(file, marker + text);
    }

    public sealed record Source(string FileName, string Label, string? Original = null, string? MeetingId = null)
    {
        public bool Available => Original == null ||
            Workspace.ReadMeta(Original) is { EndedAt: not null } meta && meta.Id == MeetingId &&
            meta.Confidential != true && meta.SentAnyway != true && File.Exists(FileName);

        public string Load()
        {
            if (!Available) throw new IOException("Meeting unavailable.");
            Root(Path.GetDirectoryName(FileName)!);
            var text = Read(FileName);
            if (MeetingId != null)
            {
                var marker = $"<!-- Minutes {MeetingId.ToUpperInvariant()} -->\n";
                if (!text.StartsWith(marker, StringComparison.Ordinal)) throw new IOException("Unrecognised export.");
                text = text[marker.Length..];
            }
            else if (text.StartsWith("<!-- Minutes ", StringComparison.Ordinal)) throw new IOException("Unverified export.");
            text = text.Trim();
            if (text.Length == 0) throw new IOException("Empty memory note.");
            return text.Length <= 2000 ? text : text[..(char.IsHighSurrogate(text[1999]) ? 1999 : 2000)];
        }
    }

    // List names only. Resolve generated exports against the local meeting privacy state.
    public static IReadOnlyList<Source> Sources(string path, string current, Workspace workspace)
    {
        if (path.Length == 0) return [];
        var root = Root(path);
        if (File.Exists(Path.Combine(root, "meta.json"))) throw new IOException("Choose a notes folder.");
        var notes = new List<Source>();
        var exports = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var file in new DirectoryInfo(root).EnumerateFiles())
        {
            var name = file.Name;
            if (name.StartsWith('.') || !name.EndsWith(".md", StringComparison.OrdinalIgnoreCase) ||
                (file.Attributes & (FileAttributes.Hidden | FileAttributes.ReparsePoint)) != 0) continue;
            if (name.StartsWith("Minutes-", StringComparison.OrdinalIgnoreCase) &&
                Guid.TryParseExact(name[8..^3], "D", out _)) exports.Add(name);
            else notes.Add(new(file.FullName, name));
        }
        notes.Sort((a,b) => StringComparer.CurrentCultureIgnoreCase.Compare(a.Label, b.Label));
        if (exports.Count == 0) return notes;
        var recent = new List<Source>();
        foreach (var meeting in workspace.Meetings())
        {
            var meta = meeting.Meta;
            if (meta.Id == current || !Guid.TryParseExact(meta.Id, "D", out var id) ||
                meta.EndedAt == null || meta.Confidential == true || meta.SentAnyway == true) continue;
            var name = $"Minutes-{id.ToString("D").ToUpperInvariant()}.md";
            if (!exports.Remove(name)) continue;
            recent.Add(new(Path.Combine(root, name), Workspace.FolderName(meta.Title, meta.StartedAt), meeting.Folder, meta.Id));
        }
        return [..recent, ..notes];
    }

    // Local models sometimes repeat the suggested answer as though it was said aloud.
    public static string GroundedNotes(string notes, string memory, string speech, string previous)
    {
        if (memory.Length == 0) return notes;
        static IEnumerable<string> Numbers(string value) =>
            System.Text.RegularExpressions.Regex.Matches(value, @"\d+").Select(m => m.Value);
        var external = Numbers(memory).Except(Numbers(speech)).Except(Numbers(previous));
        if (!external.Intersect(Numbers(notes)).Any()) return notes;
        return previous.Length == 0 ? speech[Math.Max(0, speech.Length - 300)..] : previous;
    }

    private static string Root(string path)
    {
        if (!Path.IsPathFullyQualified(path) || !Directory.Exists(path) ||
            File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint)) throw new IOException("Invalid memory folder.");
        return path;
    }

    private static string Read(string path)
    {
        var file = new FileInfo(path);
        if (!file.Exists || file.Attributes.HasFlag(FileAttributes.ReparsePoint) || file.Length > 1_048_576)
            throw new IOException("Invalid memory file.");
        return File.ReadAllText(path);
    }
}
