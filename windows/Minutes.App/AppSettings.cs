using Minutes.Core;
using System.Globalization;

namespace Minutes.App;
public sealed class AppSettings
{
    public static string Support => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Minutes");
    private static string FileName => Path.Combine(Support, "settings.json");
    public string WorkspacePath { get; set; } = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "Meetings");
    public Dictionary<string, string> AppModes { get; set; } = [];
    public string RecordMode { get; set; } = "screen";
    public string VideoQuality { get; set; } = "balanced";
    public string SpeechLanguage { get; set; } = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "th" ? "th" : "auto";
    public string TranscriptionProvider { get; set; } = "local";
    public Dictionary<string, HttpModelProfile> HttpModels { get; set; } = [];
    public (HttpModelProfile Profile, string? Key) Connection(string id)
    {
        var profile = HttpModels.GetValueOrDefault(id) ?? new HttpModelProfile { Endpoint = id.EndsWith("-api") ? "https://api.openai.com/v1" : "http://127.0.0.1:8000/v1", Model = id.StartsWith("asr-") ? "whisper-1" : "" };
        return (profile, ConnectionKey(id, profile).Read());
    }
    internal static ProtectedTokenStore ConnectionKey(string id, HttpModelProfile profile)
    {
        var hash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(profile.Endpoint)));
        return new ProtectedTokenStore("http-" + id + "-" + hash);
    }
    public static ITokenStore AccountStore(string provider) => provider is "openrouter" or "chatgpt"
        ? new ProtectedTokenStore("signin-" + provider) : throw new ArgumentException("Unknown provider");
    public string MemoryFolder { get; set; } = "";
    public bool MemoryExport { get; set; }
    public string PersonalDictionary { get; set; } = "";
    public string HostId { get; set; } = "urn:uuid:" + Guid.NewGuid().ToString();
    public BrowserAI.Registration? Registration { get; set; }
    public bool SeenChatGPTWelcome { get; set; }
    public Dictionary<string, string[]> AccountModels { get; set; } = [];
    public IReadOnlyList<string> Choices(string provider) => provider is "openrouter" or "chatgpt"
        ? AccountModels.GetValueOrDefault(provider) ?? [] : ModelCatalog.Models(provider);
    public static bool FirstLaunch => !File.Exists(FileName);
    public string SummaryProvider { get; set; } = "claude";
    public Dictionary<string, string> ProviderModels { get; set; } = [];
    public string SummaryModel { get; set; } = "sonnet";
    public string BriefingMode { get; set; } = "request";
    public string? BriefingVoiceThai { get; set; }
    public string? BriefingVoiceEnglish { get; set; }
    public int BriefingRate { get; set; } = 2;
    public string SummaryLanguage { get; set; } = "thai";
    public bool AskAnyApp { get; set; }
    public bool CheckForUpdatesAutomatically { get; set; } = true;
    public HashSet<string> MeetingAppsOff { get; set; } = new(StringComparer.OrdinalIgnoreCase);
    public HashSet<string> MeetingAppsOn { get; set; } = new(StringComparer.OrdinalIgnoreCase);
    public HashSet<string> AlwaysRecord { get; set; } = new(StringComparer.OrdinalIgnoreCase);
    public int AutoStopSeconds { get; set; } = 30;
    public bool SummaryPictures { get; set; } = true;
    public bool AutoSummarise { get; set; }
    public bool SeparateSpeakers { get; set; } = true;
    public bool CompressAudio { get; set; } = true;
    public bool TitleFromCalendar { get; set; } = true;
    public bool ConfidentialExternal { get; set; } = true;
    public int KeepVideoDays { get; set; } = 90;
    public int KeepAudioDays { get; set; }
    public bool DeleteOnDrive { get; set; }
    public string SyncMode { get; set; } = "off";
    public string? GoogleClientID { get; set; }
    public string? SyncFolder { get; set; }
    public bool DriveUploadText { get; set; } = true;
    public bool DriveUploadMedia { get; set; } = true;
    public bool SyncFolderPerGroup { get; set; } = true;
    public Dictionary<string, string> ToolPaths { get; set; } = [];
    public static AppSettings Load() { try { return JsonFiles.Read<AppSettings>(FileName) ?? new(); } catch (Exception e) when (e is IOException or System.Text.Json.JsonException) { return new(); } }
    public void Save() => JsonFiles.Write(FileName, this);
    public string? FindTool(string name) => ToolProcess.Find(name, ToolPaths.GetValueOrDefault(name));
}
