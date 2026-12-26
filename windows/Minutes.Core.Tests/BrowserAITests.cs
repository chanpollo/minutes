using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Minutes.Core;
using Xunit;

namespace Minutes.Core.Tests;

public class BrowserAITests
{
    private sealed class Store : ITokenStore
    {
        public string? Value;
        public string? Read() => Value;
        public void Save(string data) => Value = data;
        public void Delete() => Value = null;
    }
    private sealed class Stub(Func<HttpRequestMessage, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancel) => send(request);
    }
    private static HttpResponseMessage Json(object data) => new(HttpStatusCode.OK) { Content = new StringContent(JsonSerializer.Serialize(data)) };

    [Fact]
    public async Task BrowserCodeHasNoCallbackOrSecretInLink()
    {
        var attempt = new BrowserAI.Attempt("openrouter", "");
        var query = GoogleOAuth.ParseQuery(attempt.Link().Query);
        Assert.Equal("openrouter.ai", attempt.Link().Host);
        Assert.False(query.ContainsKey("callback_url"));
        Assert.False(query.ContainsKey("code_verifier"));
        var store = new Store();
        using var client = new BrowserAI(store, new Stub(async req => {
            Assert.Equal("https://openrouter.ai/api/v1/auth/keys", req.RequestUri!.AbsoluteUri);
            var fields = JsonSerializer.Deserialize<Dictionary<string,string>>(await req.Content!.ReadAsStringAsync())!;
            Assert.Equal("fixture", fields["code"]);
            Assert.Equal(query["code_challenge"], GoogleOAuth.Challenge(fields["code_verifier"]));
            return Json(new { key = "test-key" });
        }));
        await Assert.ThrowsAsync<IOException>(() => attempt.OpenRouterAsync(client, "sk-wrong", default));
        var account = await attempt.OpenRouterAsync(client, " fixture\n", default);
        Assert.Null(store.Value);
        await client.SaveAsync(account, default);
        Assert.NotNull(store.Value);
        await client.DisconnectAsync();
        Assert.Null(store.Value);
    }

    [Fact]
    public async Task SignedChatGPTCallbackRefreshAndSummary()
    {
        using var rsa = RSA.Create(2048);
        var key = rsa.ExportParameters(false);
        var encode = GoogleOAuth.Base64Url;
        var store = new Store();
        string? nonce = null;
        using var client = new BrowserAI(store, new Stub(async req => {
            switch (req.RequestUri!.AbsolutePath)
            {
                case "/api/accounts/oauth/token":
                    var form = GoogleOAuth.ParseQuery(await req.Content!.ReadAsStringAsync());
                    Assert.Equal("fixture", form["client_id"]);
                    if (form["grant_type"] == "refresh_token")
                    {
                        Assert.Equal("renew", form["refresh_token"]);
                        return Json(new { access_token = "new", refresh_token = "rotate", expires_in = 3600 });
                    }
                    var message = encode(JsonSerializer.SerializeToUtf8Bytes(new { alg = "RS256", kid = "test" })) + "." +
                        encode(JsonSerializer.SerializeToUtf8Bytes(new { iss = "https://auth.openai.com", exp = DateTimeOffset.UtcNow.ToUnixTimeSeconds() + 500,
                            aud = "fixture", sub = "test", nonce }));
                    var signature = rsa.SignData(Encoding.ASCII.GetBytes(message), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
                    return Json(new { id_token = message + "." + encode(signature), access_token = "old", refresh_token = "renew",
                        expires_in = 60, scope = "openid chatgpt.tokens.use.direct" });
                case "/.well-known/jwks.json":
                    return Json(new { keys = new[] { new { kty = "RSA", kid = "test", alg = "RS256", use = "sig", n = encode(key.Modulus!), e = encode(key.Exponent!) } } });
                case "/v1/models":
                    Assert.Equal("old", req.Headers.Authorization!.Parameter);
                    return Json(new { models = new[] { new { slug = "one", visibility = "list" }, new { slug = "two", visibility = "hidden" } } });
                case "/v1/responses":
                    Assert.Equal("new", req.Headers.Authorization!.Parameter);
                    using (var body = JsonDocument.Parse(await req.Content!.ReadAsStringAsync()))
                    {
                        Assert.False(body.RootElement.GetProperty("store").GetBoolean());
                        Assert.True(body.RootElement.GetProperty("stream").GetBoolean());
                    }
                    return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("data: {\"type\":\"response.output_text.delta\",\"delta\":\"ok\"}\n\ndata: {\"type\":\"response.completed\"}\n") };
                default: throw new InvalidOperationException();
            }
        }));
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        var pending = new BrowserAI.Attempt("chatgpt", "urn:uuid:" + Guid.NewGuid());
        Task? browser = null;
        var account = await pending.ChatGPTAsync(client, link => {
            var query = GoogleOAuth.ParseQuery(link.Query);
            Assert.Equal("dynamic_agent_client", query["client_id"]);
            nonce = query["nonce"];
            browser = Task.Run(async () => {
                using var http = new HttpClient(new HttpClientHandler { UseProxy = false });
                var callback = query["redirect_uri"] + "?client_id=fixture&code=fake&state=";
                using var wrong = await http.GetAsync(callback + "stale", timeout.Token);
                Assert.Equal(HttpStatusCode.BadRequest, wrong.StatusCode);
                using var ok = await http.GetAsync(callback + query["state"], timeout.Token);
                Assert.True(ok.IsSuccessStatusCode);
            });
        }, timeout.Token);
        await browser!;
        Assert.Equal("one", Assert.Single(account.Models));
        await client.SaveAsync(account, default);
        Assert.Equal("ok", await client.RunAsync(new("chatgpt", "one"), "test", "text", default));
        Assert.Contains("rotate", store.Value!);
        Assert.Throws<IOException>(() => BrowserAI.ResponseText("data: {\"type\":\"response.output_text.delta\",\"delta\":\"partial\"}\n"));
    }

    [Fact]
    public void LiveDraftAndPrivacy()
    {
        Assert.Equal("เราจะส่งรายงานวันไหนคะ", LiveUpdate.QuestionFragment("ขอถามอีกครั้งค่ะ เราจะส่งรายงานวันไหนคะ"));
        Assert.True(LiveUpdate.NeedsReply("กำหนดส่งวันไหนคะ", ""));
        Assert.True(LiveUpdate.NeedsReply("", "When"));
        Assert.False(LiveUpdate.NeedsReply("กำหนดส่งวันไหนคะ วันจันทร์หน้า", ""));
        Assert.EndsWith("When?", LiveUpdate.Input("Monday", "", "When?"));
        Assert.Contains("Potential question", LiveUpdate.Input("", "กำหนดส่งวันไหนคะ"));
        Assert.DoesNotContain("Potential question", LiveUpdate.Input("กำหนดส่งวันไหนคะ", "รับทราบ"));
        var draft = LiveUpdate.Parse("""{"summary":"วันนี้","question":"กี่โมง","reply":"9:00"}""");
        Assert.Equal("กี่โมง", draft.Question);
        Assert.Equal("9:00", draft.Reply);
        Assert.Empty(LiveUpdate.Parse("""{"summary":"test","question":"","reply":"stale"}""").Reply);
        Assert.Throws<InvalidDataException>(() => LiveUpdate.Parse("test"));
        var meta = new MeetingMeta { Id = "test" };
        Assert.True(LiveUpdate.CanRun(meta, meta.Id));
        Assert.False(LiveUpdate.CanRun(meta, "other"));
        meta.Note = true;
        Assert.False(LiveUpdate.CanRun(meta, meta.Id));
        Assert.False(LiveUpdate.CanRun(meta, meta.Id, new MeetingMeta { Id = meta.Id, Confidential = true }));
        meta.Note = false;
        meta.Confidential = true;
        Assert.False(LiveUpdate.CanRun(meta, meta.Id));
        meta.Confidential = false;
        meta.EndedAt = DateTimeOffset.UtcNow;
        Assert.False(LiveUpdate.CanRun(meta, meta.Id));
    }

    [Fact]
    public void VocabularyAndModelRoundTrips()
    {
        Assert.Null(PersonalDictionary.Prompt(",\n"));
        Assert.Equal("Meeting vocabulary API นาที rollback", PersonalDictionary.Prompt("API,\napi, นาที, rollback"));
        foreach (var id in new[] { "openrouter:openrouter/auto", "chatgpt:fixture" })
            Assert.Equal(id, SummaryModel.Parse(id).RawValue);
    }
}
