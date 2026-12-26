using Minutes.Core;
using Xunit;

namespace Minutes.Core.Tests;

public sealed class MeetingMemoryTests : IDisposable
{
    private readonly string root = Directory.CreateTempSubdirectory().FullName;
    private readonly MeetingMeta meta = new() { EndedAt = DateTimeOffset.Now };
    private string Folder => Path.Combine(root, "meeting");
    private string Memory => Path.Combine(root, "memory");
    private string Summary => Path.Combine(Folder, "summary.md");
    private string Copy => Path.Combine(Memory, $"Minutes-{meta.Id}.md");
    private string ContextFile => Path.Combine(Memory, "MEMORY.md");

    public MeetingMemoryTests()
    {
        Directory.CreateDirectory(Folder);
        Directory.CreateDirectory(Memory);
        Workspace.WriteMeta(Folder, meta);
        File.WriteAllText(Summary, "Decision A");
        File.WriteAllText(Path.Combine(Folder, "transcript.md"), "Private");
    }
    public void Dispose() => Directory.Delete(root, true);

    [Fact]
    public void OnlySummaryUpdatesInPlace()
    {
        MeetingMemory.Save(Summary, meta.Id, "");
        Assert.False(File.Exists(Copy));
        MeetingMemory.Save(Summary, meta.Id, Memory);
        Assert.EndsWith("Decision A", File.ReadAllText(Copy));
        File.WriteAllText(Summary, "Decision B");
        MeetingMemory.Save(Summary, meta.Id, Memory);
        Assert.Single(Directory.GetFiles(Memory));
        Assert.Equal($"<!-- Minutes {meta.Id} -->\nDecision B", File.ReadAllText(Copy));
    }

    [Fact]
    public void ConsentToSummarizeNeverOverridesConfidentiality()
    {
        meta.Confidential = meta.SentAnyway = true;
        Workspace.WriteMeta(Folder, meta);
        MeetingMemory.Save(Summary, meta.Id, Memory);
        meta.Confidential = meta.SentAnyway = null;
        meta.EndedAt = null;
        Workspace.WriteMeta(Folder, meta);
        MeetingMemory.Save(Summary, meta.Id, Memory);
        meta.EndedAt = DateTimeOffset.Now;
        Workspace.WriteMeta(Folder, meta);
        MeetingMemory.Save(Path.Combine(Folder, "transcript.md"), meta.Id, Memory);
        MeetingMemory.Save(Summary, "../other", Memory);
        Assert.Empty(Directory.GetFiles(Memory));
    }

    [Fact]
    public void ForeignFilesAreProtected()
    {
        File.WriteAllText(Copy, "External");
        Assert.Throws<IOException>(() => MeetingMemory.Save(Summary, meta.Id, Memory));
        Assert.Equal("External", File.ReadAllText(Copy));
        if (!OperatingSystem.IsWindows())
        {
            File.CreateSymbolicLink(ContextFile, Summary);
        }
        var only = Assert.Single(MeetingMemory.Sources(Memory, "", new Workspace(root)));
        Assert.Equal(Copy, only.FileName);
        Assert.Throws<IOException>(() => only.Load());
    }

    [Fact]
    public void RoundTripRequiresCurrentNonConfidentialSource()
    {
        var workspace = new Workspace(root);
        MeetingMemory.Save(Summary, meta.Id, Memory);
        Assert.Empty(MeetingMemory.Sources(Memory, meta.Id, workspace));
        var source = Assert.Single(MeetingMemory.Sources(Memory, "", workspace));
        Assert.Contains(meta.Title, source.Label);
        Assert.Equal("Decision A", source.Load());
        workspace.Update(Folder, m => m.Confidential = true);
        Assert.False(source.Available);
        Assert.Throws<IOException>(() => source.Load());
        Assert.Empty(MeetingMemory.Sources(Memory, "", workspace));
        Directory.Delete(Folder, true);
        Assert.Empty(MeetingMemory.Sources(Memory, "", workspace));
    }

    [Fact]
    public void VaultPickerReadsOnlySelectedTopLevelNote()
    {
        var workspace = new Workspace(root);
        Directory.CreateDirectory(Path.Combine(Memory, "archive"));
        foreach (var name in new[] { "Project A.md", "Project B.md", ".private.md", "private.txt", "archive/Hidden.md" })
            File.WriteAllText(Path.Combine(Memory, name), name);
        var notes = MeetingMemory.Sources(Memory, "", workspace);
        Assert.Equal(new[] { "Project A.md", "Project B.md" }, notes.Select(s => s.Label));
        Assert.Equal("Project B.md", notes[1].Load());
        if (!OperatingSystem.IsWindows())
        {
            File.Delete(notes[1].FileName);
            File.CreateSymbolicLink(notes[1].FileName, Summary);
            Assert.Throws<IOException>(() => notes[1].Load());
        }
        Assert.Throws<IOException>(() => MeetingMemory.Sources(Folder, "", workspace));
    }

    [Fact]
    public void ReferenceNumbersStayOutOfSpokenNotes()
    {
        Assert.Equal("Rate?", MeetingMemory.GroundedNotes("Rate 735", "735", "Rate?", ""));
        Assert.Equal("Rate 735", MeetingMemory.GroundedNotes("Rate 735", "735", "We measured 735", ""));
    }

    [Fact]
    public void ExternalContextIsBoundedAndSeparateFromSpeech()
    {
        Assert.Empty(MeetingMemory.Sources("", "", new Workspace(root)));
        Assert.Empty(MeetingMemory.Sources(Memory, "", new Workspace(root)));
        File.WriteAllText(ContextFile, new string('a', 2000) + "secret");
        var background = Assert.Single(MeetingMemory.Sources(Memory, "", new Workspace(root))).Load();
        Assert.Equal(2000, background.Length);
        Assert.DoesNotContain("secret", background);
        foreach (var mode in Enum.GetValues<LiveMode>())
        {
            Assert.DoesNotContain(background, LiveUpdate.Input("", "Hi", mode: mode));
            var input = LiveUpdate.Input("", "Hi", mode: mode, memory: background);
            Assert.Contains(background, input);
            Assert.EndsWith("NEW speech:\nHi", input);
        }
    }
}
