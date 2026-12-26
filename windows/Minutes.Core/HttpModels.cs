using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;

namespace Minutes.Core;
public sealed record HttpModelProfile
{
    public string Endpoint { get; init; } = "";
    public string Model { get; init; } = "";
    public bool Allowed { get; init; }
    public bool Timestamped { get; init; } = true;
    public Uri Url(string resource)
    {
        if (!Uri.TryCreate(Endpoint, UriKind.Absolute, out var uri) || string.IsNullOrEmpty(uri.Host)
            || uri.UserInfo.Length > 0 || uri.Query.Length > 0 || uri.Fragment.Length > 0
            || !(uri.Scheme == "https" || (uri.Scheme == "http" && new[] { "localhost", "127.0.0.1", "[::1]", "::1" }.Contains(uri.Host))))
            throw new IOException("Use an HTTPS base URL, or HTTP on localhost. Do not put credentials or query parameters in the URL.");
        return new Uri(Endpoint.TrimEnd('/') + "/" + resource);
    }
    public void Validate(bool requireModel = true)
    {
        _ = Url("models");
        if (!Allowed) throw new IOException("Enable sending data to this endpoint in API & Remote settings first.");
        if (requireModel && string.IsNullOrWhiteSpace(Model)) throw new IOException("Enter a model ID in API & Remote settings.");
    }
}
public sealed class HttpModelClient : IDisposable
{
    private readonly HttpClient http;
    public HttpModelClient(HttpMessageHandler? handler = null) => http = new(handler ?? new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false }) { Timeout = TimeSpan.FromMinutes(20) };
    private async Task<JsonDocument> SendAsync(HttpModelProfile profile, string resource, string? key, HttpContent? body, CancellationToken cancel)
    {
        profile.Validate(resource != "models");
        using var request = new HttpRequestMessage(body == null ? HttpMethod.Get : HttpMethod.Post, profile.Url(resource)) { Content = body };
        if (!string.IsNullOrEmpty(key))
        {
            try { request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", key); }
            catch (FormatException) { throw new IOException("API key contains invalid characters."); }
        }
        HttpResponseMessage response;
        try { response = await http.SendAsync(request, cancel); }
        catch (HttpRequestException) { throw new IOException("Cannot connect to the model endpoint."); }
        using (response)
        {
            // Do not persist provider error bodies: they can echo private input or credentials.
            if (!response.IsSuccessStatusCode) throw new IOException($"Model endpoint returned HTTP {(int)response.StatusCode}. Check endpoint, credentials and model support.");
            try { return JsonDocument.Parse(await response.Content.ReadAsStringAsync(cancel)); }
            catch (JsonException) { throw new IOException("The model endpoint returned invalid JSON."); }
        }
    }
    public async Task<string> ChatAsync(HttpModelProfile profile, string? key, string system, string input, string? model = null, CancellationToken cancel = default)
    {
        using var body = JsonContent.Create(new { model = string.IsNullOrWhiteSpace(model) ? profile.Model : model, stream = false, messages = new[] { new { role = "system", content = system }, new { role = "user", content = input } } });
        using var json = await SendAsync(profile, "chat/completions", key, body, cancel);
        try
        {
            var choice = json.RootElement.GetProperty("choices")[0];
            if (choice.TryGetProperty("finish_reason", out var reason) && reason.GetString() == "length") throw new IOException("The model truncated its summary. Use a larger context/output budget.");
            var text = choice.GetProperty("message").GetProperty("content").GetString();
            return string.IsNullOrWhiteSpace(text) ? throw new IOException("The model returned an empty summary.") : text;
        }
        catch (Exception e) when (e is KeyNotFoundException or InvalidOperationException or IndexOutOfRangeException) { throw new IOException("Unsupported summary response."); }
    }
    public async Task<string[]> ModelsAsync(HttpModelProfile profile, string? key, CancellationToken cancel = default)
    {
        using var json = await SendAsync(profile, "models", key, null, cancel);
        try { return json.RootElement.GetProperty("data").EnumerateArray().Select(m => m.GetProperty("id").GetString()!).Order(StringComparer.Ordinal).ToArray(); }
        catch (Exception e) when (e is KeyNotFoundException or InvalidOperationException) { throw new IOException("Unsupported model-list response."); }
    }
    public async Task<IReadOnlyList<TranscriptLine>> TranscribeAsync(HttpModelProfile profile, string? key, byte[] wav, string language, double offset, double duration, CancellationToken cancel = default)
    {
        if (wav.Length >= 24_000_000) throw new IOException("Audio chunk exceeds the upload limit.");
        using var body = new MultipartFormDataContent();
        body.Add(new StringContent(profile.Model), "model");
        body.Add(new StringContent(profile.Timestamped ? "verbose_json" : "json"), "response_format");
        if (language != "auto") body.Add(new StringContent(language), "language");
        var audio = new ByteArrayContent(wav); audio.Headers.ContentType = new("audio/wav"); body.Add(audio, "file", "audio.wav");
        using var json = await SendAsync(profile, "audio/transcriptions", key, body, cancel);
        return ParseLines(json.RootElement, offset, duration, profile.Timestamped);
    }
    public static IReadOnlyList<TranscriptLine> ParseLines(JsonElement json, double offset, double duration, bool requireSegments = false)
    {
        var hasSegments = json.TryGetProperty("segments", out var segments) && segments.ValueKind == JsonValueKind.Array;
        if (requireSegments && (!hasSegments || (segments.GetArrayLength() == 0 && json.TryGetProperty("text", out var wholeText) && !string.IsNullOrWhiteSpace(wholeText.GetString()))))
            throw new IOException("This model did not return timestamped segments. Turn off timestamped segments to use JSON text with chunk-level timestamps.");
        if (hasSegments)
        {
            try
            {
                return segments.EnumerateArray().Select(s =>
                {
                    var start = s.GetProperty("start").GetDouble(); var end = s.GetProperty("end").GetDouble();
                    if (!double.IsFinite(start) || !double.IsFinite(end) || start < 0 || end < start || end > duration + 1) throw new IOException("Invalid transcription segment timestamps.");
                    return new TranscriptLine(start + offset, Math.Min(end, duration) + offset, s.GetProperty("text").GetString() ?? "");
                }).OrderBy(s => s.Start).ToArray();
            }
            catch (Exception e) when (e is KeyNotFoundException or InvalidOperationException or FormatException) { throw new IOException("Invalid transcription segments."); }
        }
        if (!json.TryGetProperty("text", out var text) || text.ValueKind != JsonValueKind.String) throw new IOException("Transcription response has no text.");
        return string.IsNullOrWhiteSpace(text.GetString()) ? [] : [new(offset, offset + duration, text.GetString()!)];
    }
    public void Dispose() => http.Dispose();
}
