using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Minutes.Core;

public static class PersonalDictionary
{
    public static string? SpeechHint(string source, string language, string reference = "")
    {
        if (Prompt(source) is { } custom) return custom;
        if (language != "th") return null;
        string[] technical = ["นักพัฒนา", "โปรแกรม", "ซอฟต์แวร์", "ฐานข้อมูล", "เซิร์ฟเวอร์", "ทดสอบระบบ", "backend", "frontend", "software", "developer", "server", "database", "api", "devops"];
        return technical.Any(term => reference.Contains(term, StringComparison.OrdinalIgnoreCase)) ? "การประชุมภาษาไทย ระบบค้นหา แคช เซิร์ฟเวอร์ ประสิทธิภาพ เร็วขึ้น ฐานข้อมูล API ทีมพัฒนา" : null;
    }

    public static string? Prompt(string source)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var result = "";
        foreach (var part in source.Split([',', '\r', '\n']))
        {
            var term = string.Join(" ", part.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
            if (term.Length == 0 || Encoding.UTF8.GetByteCount(term) > 80 || term.Any(char.IsControl) || !seen.Add(term)) continue;
            if (Encoding.UTF8.GetByteCount(result + " " + term) > 400) break;
            result += " " + term;
        }
        return result.Length == 0 ? null : "Meeting vocabulary" + result;
    }
}

public sealed class BrowserAI : IDisposable
{
    public const string Router = "https://openrouter.ai/api/v1";
    private const string Api = "https://api.openai.com/v1";
    private const string Issuer = "https://auth.openai.com";
    private const string TokenUrl = Issuer + "/api/accounts/oauth/token";
    private static readonly SemaphoreSlim Gate = new(1);
    private readonly HttpClient http;
    private readonly ITokenStore store;

    public BrowserAI(ITokenStore store, HttpMessageHandler? handler = null)
    {
        this.store = store;
        http = new HttpClient(handler ?? new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false })
            { Timeout = TimeSpan.FromMinutes(20) };
    }

    public sealed record Registration(string Client, string Subject);
    public sealed record Account(string Access, string[] Models, Registration? Registration = null,
        string? Refresh = null, DateTimeOffset? Expires = null);
    private static IOException Failure() => new("Sign-in failed or expired. Start a new sign-in.");
    private static string RandomValue() => GoogleOAuth.Base64Url(RandomNumberGenerator.GetBytes(32));
    private static string? Field(JsonElement json, string key) =>
        json.ValueKind == JsonValueKind.Object && json.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;

    public sealed class Attempt(string provider, string host, Registration? previous = null)
    {
        public string Provider { get; } = provider;
        private readonly string verifier = RandomValue();
        private readonly string state = RandomValue();
        private readonly string nonce = RandomValue();
        public DateTimeOffset Expires { get; } = DateTimeOffset.UtcNow.AddMinutes(10);
        public Uri Link(string redirect = "")
        {
            var fields = new Dictionary<string, string> { ["code_challenge"] = GoogleOAuth.Challenge(verifier), ["code_challenge_method"] = "S256" };
            if (Provider == "chatgpt")
            {
                fields["client_id"] = previous?.Client ?? "dynamic_agent_client";
                if (previous == null) fields["agent_name_hint"] = "Minutes";
                fields["state"] = state;
                fields["nonce"] = nonce;
                fields["ext_agent_host_id"] = host;
                fields["response_type"] = "code";
                fields["redirect_uri"] = redirect;
                fields["scope"] = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct";
                fields["resource"] = Api;
            }
            else if (Provider == "openrouter") fields["key_label"] = "Minutes";
            else throw Failure();
            var endpoint = Provider == "chatgpt" ? Issuer + "/api/accounts/authorize" : "https://openrouter.ai/auth";
            return new Uri(endpoint + "?" + string.Join("&", fields.Select(p => p.Key + "=" + Uri.EscapeDataString(p.Value))));
        }

        public async Task<Account> OpenRouterAsync(BrowserAI auth, string code, CancellationToken cancel)
        {
            code = code.Trim();
            if (Provider != "openrouter" || DateTimeOffset.UtcNow >= Expires || code.Length is 0 or > 4096 ||
                code.Any(char.IsWhiteSpace) || code.Contains("://") || code.StartsWith("sk-", StringComparison.Ordinal)) throw Failure();
            var data = await auth.SendAsync(Router + "/auth/keys",
                JsonContent.Create(new { code, code_verifier = verifier, code_challenge_method = "S256" }), cancel);
            return new Account(Field(data, "key") is { Length: > 0 } key ? key : throw Failure(), ["openrouter/auto"]);
        }

        public async Task<Account> ChatGPTAsync(BrowserAI auth, Action<Uri> open, CancellationToken cancel)
        {
            if (Provider != "chatgpt") throw Failure();
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancel);
            timeout.CancelAfter(TimeSpan.FromMinutes(10));
            using var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            var redirect = $"http://127.0.0.1:{((IPEndPoint)listener.LocalEndpoint).Port}/auth/callback";
            open(Link(redirect));
            while (true)
            {
                using var connection = await listener.AcceptTcpClientAsync(timeout.Token);
                await using var stream = connection.GetStream();
                using var read = CancellationTokenSource.CreateLinkedTokenSource(timeout.Token);
                read.CancelAfter(TimeSpan.FromSeconds(4));
                Dictionary<string, string>? query = null;
                try
                {
                    var buffer = new byte[16384];
                    int length = 0;
                    while (length < buffer.Length)
                    {
                        var n = await stream.ReadAsync(buffer.AsMemory(length), read.Token);
                        if (n == 0) break;
                        length += n;
                        if (buffer.AsSpan(0, length).IndexOf("\r\n\r\n"u8) >= 0) break;
                    }
                    var line = Encoding.ASCII.GetString(buffer, 0, length).Split("\r\n")[0].Split(' ');
                    if (line.Length == 3 && line[0] == "GET" && line[1].StartsWith("/auth/callback?", StringComparison.Ordinal))
                    {
                        var raw = line[1].Split('?', 2)[1];
                        var fields = GoogleOAuth.ParseQuery(raw);
                        if (fields.Count == raw.Split('&').Length && fields.GetValueOrDefault("state") == state) query = fields;
                    }
                    var body = query == null ? "This link is out of date." : "Return to Minutes to finish signing in.";
                    await stream.WriteAsync(Encoding.ASCII.GetBytes($"HTTP/1.1 {(query == null ? "400 Bad Request" : "200 OK")}\r\nContent-Type: text/plain\r\nContent-Length: {body.Length}\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n{body}"), read.Token);
                }
                catch (OperationCanceledException) when (!timeout.IsCancellationRequested) { continue; }
                catch (IOException) { continue; }
                if (query == null) continue;
                listener.Stop();
                var id = query.GetValueOrDefault("client_id") ?? previous?.Client;
                if (query.ContainsKey("error") || string.IsNullOrEmpty(id) || id == "dynamic_agent_client" ||
                    previous != null && id != previous.Client || !query.TryGetValue("code", out var code) || code.Length == 0) throw Failure();
                var token = await auth.SendAsync(TokenUrl, new FormUrlEncodedContent(new Dictionary<string, string> {
                    ["grant_type"] = "authorization_code", ["client_id"] = id, ["resource"] = Api, ["code"] = code,
                    ["code_verifier"] = verifier, ["redirect_uri"] = redirect }), timeout.Token);
                var keys = await auth.SendAsync(Issuer + "/.well-known/jwks.json", null, timeout.Token);
                var subject = Verify(Field(token, "id_token") ?? throw Failure(), keys, id, nonce);
                if (previous != null && previous.Subject != subject) throw Failure();
                var account = Session(token, new Registration(id, subject));
                var catalog = await auth.SendAsync(Api + "/models", null, timeout.Token, account.Access);
                var models = catalog.GetProperty("models").EnumerateArray().Where(m => Field(m, "visibility") == "list")
                    .Select(m => Field(m, "slug") ?? "").Where(m => m.Length > 0).ToArray();
                return models.Length == 0 ? throw new IOException("No models available for this ChatGPT plan.") : account with { Models = models };
            }
        }
    }

    public static string Verify(string idToken, JsonElement keys, string client, string nonce)
    {
        static byte[] Decode(string part) => Convert.FromBase64String(part.Replace('-', '+').Replace('_', '/').PadRight((part.Length + 3) / 4 * 4, '='));
        var parts = idToken.Split('.');
        if (parts.Length != 3) throw Failure();
        using var header = JsonDocument.Parse(Decode(parts[0]));
        var kid = Field(header.RootElement, "kid");
        if (kid == null || Field(header.RootElement, "alg") != "RS256") throw Failure();
        var key = keys.GetProperty("keys").EnumerateArray().FirstOrDefault(k => Field(k, "kid") == kid &&
            Field(k, "kty") == "RSA" && Field(k, "alg") == "RS256" && Field(k, "use") == "sig");
        using var rsa = RSA.Create();
        rsa.ImportParameters(new RSAParameters { Modulus = Decode(Field(key, "n") ?? throw Failure()), Exponent = Decode(Field(key, "e") ?? throw Failure()) });
        if (!rsa.VerifyData(Encoding.ASCII.GetBytes(parts[0] + "." + parts[1]), Decode(parts[2]), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1)) throw Failure();
        using var doc = JsonDocument.Parse(Decode(parts[1]));
        var claims = doc.RootElement;
        var aud = claims.GetProperty("aud");
        if (Field(claims, "iss") != Issuer || Field(claims, "nonce") != nonce ||
            !(Field(claims, "aud") == client || aud.ValueKind == JsonValueKind.Array && aud.GetArrayLength() == 1 && aud[0].GetString() == client) ||
            claims.GetProperty("exp").GetInt64() <= DateTimeOffset.UtcNow.ToUnixTimeSeconds()) throw Failure();
        return Field(claims, "sub") is { Length: > 0 } sub ? sub : throw Failure();
    }

    private static Account Session(JsonElement json, Registration id, Account? previous = null)
    {
        var scope = Field(json, "scope");
        if ((previous == null || scope != null) && scope?.Split(' ').Contains("chatgpt.tokens.use.direct") != true)
            throw new IOException("ChatGPT plan usage was not granted. Enable it in ChatGPT or choose another option.");
        var refresh = Field(json, "refresh_token") ?? previous?.Refresh;
        if (Field(json, "access_token") is not { Length: > 0 } access || string.IsNullOrEmpty(refresh) ||
            !json.TryGetProperty("expires_in", out var expiry) || !expiry.TryGetInt32(out var seconds) || seconds <= 0) throw Failure();
        return new Account(access, previous?.Models ?? [], id, refresh, DateTimeOffset.UtcNow.AddSeconds(seconds));
    }

    private async Task<JsonElement> SendAsync(string url, HttpContent? content, CancellationToken cancel, string? bearer = null)
    {
        using var req = new HttpRequestMessage(content == null ? HttpMethod.Get : HttpMethod.Post, url) { Content = content };
        if (bearer != null) req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        timeout.CancelAfter(TimeSpan.FromSeconds(25));
        using var response = await http.SendAsync(req, timeout.Token);
        if (!response.IsSuccessStatusCode) throw Failure();
        using var json = JsonDocument.Parse(await response.Content.ReadAsStreamAsync(timeout.Token));
        return json.RootElement.Clone();
    }

    public async Task SaveAsync(Account value, CancellationToken cancel)
    {
        await Gate.WaitAsync(cancel);
        try { cancel.ThrowIfCancellationRequested(); store.Save(JsonSerializer.Serialize(value)); }
        finally { Gate.Release(); }
    }

    public async Task DisconnectAsync()
    {
        await Gate.WaitAsync();
        Account? account;
        try
        {
            var old = store.Read();
            store.Delete();
            account = old == null ? null : JsonSerializer.Deserialize<Account>(old);
        }
        finally { Gate.Release(); }
        if (account?.Refresh == null || account.Registration == null) return;
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        using var body = new FormUrlEncodedContent(new Dictionary<string, string> { ["token"] = account.Refresh,
            ["client_id"] = account.Registration.Client, ["token_type_hint"] = "refresh_token" });
        using var response = await http.PostAsync(Issuer + "/api/accounts/oauth/revoke", body, timeout.Token);
        response.EnsureSuccessStatusCode();
    }

    public async Task<string> RunAsync(SummaryModel model, string system, string input, CancellationToken cancel)
    {
        string token;
        await Gate.WaitAsync(cancel);
        try
        {
            var saved = JsonSerializer.Deserialize<Account>(store.Read() ?? throw Failure()) ?? throw Failure();
            if (!saved.Models.Contains(model.Name) || (model.Provider == "chatgpt") != (saved.Registration != null)) throw Failure();
            if (saved.Registration != null && saved.Refresh != null && saved.Expires < DateTimeOffset.UtcNow.AddSeconds(90))
            {
                var response = await SendAsync(TokenUrl, new FormUrlEncodedContent(new Dictionary<string, string> {
                    ["grant_type"] = "refresh_token", ["client_id"] = saved.Registration.Client, ["resource"] = Api,
                    ["refresh_token"] = saved.Refresh }), CancellationToken.None);
                saved = Session(response, saved.Registration, saved);
                store.Save(JsonSerializer.Serialize(saved));
            }
            token = saved.Access;
        }
        finally { Gate.Release(); }
        if (model.Provider == "openrouter")
        {
            using var router = new HttpModelClient();
            return await router.ChatAsync(new HttpModelProfile { Endpoint = Router, Model = model.Name, Allowed = true }, token, system, input, cancel: cancel);
        }
        if (model.Provider != "chatgpt") throw Failure();
        using var req = new HttpRequestMessage(HttpMethod.Post, Api + "/responses");
        req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        req.Headers.Accept.Add(new("text/event-stream"));
        req.Content = JsonContent.Create(new { model = model.Name, instructions = system, input = new[] { new { role = "user", content = input } }, stream = true, store = false });
        using var res = await http.SendAsync(req, cancel);
        if (!res.IsSuccessStatusCode) throw new IOException($"ChatGPT returned HTTP {(int)res.StatusCode}. Check sign-in and plan usage.");
        return ResponseText(await res.Content.ReadAsStringAsync(cancel));
    }

    public static string ResponseText(string stream)
    {
        var output = new StringBuilder();
        foreach (var line in stream.Split('\n').Where(l => l.StartsWith("data:", StringComparison.Ordinal)))
        {
            using var doc = JsonDocument.Parse(line[5..]);
            switch (Field(doc.RootElement, "type"))
            {
                case "response.output_text.delta": output.Append(Field(doc.RootElement, "delta")); break;
                case "response.completed" when output.ToString().Trim().Length > 0: return output.ToString();
                case "response.failed": case "response.incomplete": case "error": throw new IOException("ChatGPT could not complete this summary.");
            }
        }
        throw new IOException("Incomplete ChatGPT response. Please retry.");
    }
    public void Dispose() => http.Dispose();
}
