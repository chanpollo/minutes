using System.Net;
using System.Text;
using System.Text.Json;
using Minutes.Core;
using Xunit;

namespace Minutes.Core.Tests;
public sealed class HttpModelsTests
{
    private sealed class Handler(Func<HttpRequestMessage, Task<HttpResponseMessage>> reply) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => reply(request);
    }
    private static HttpResponseMessage Json(string text, HttpStatusCode status = HttpStatusCode.OK) => new(status) { Content = new StringContent(text, Encoding.UTF8, "application/json") };
    private static HttpModelProfile Profile => new() { Endpoint = "https://example.com/v1", Model = "test", Allowed = true };
    [Theory]
    [InlineData("http://example.com/v1")]
    [InlineData("https://user:secret@example.com/v1")]
    [InlineData("https://example.com/v1?key=secret")]
    [InlineData("file:///tmp/model")]
    public void RejectsUnsafeEndpoint(string endpoint) => Assert.Throws<IOException>(() => (Profile with { Endpoint = endpoint }).Validate());
    [Fact] public async Task ConsentIsRequiredBeforeSending()
    {
        var calls = 0;
        using var client = new HttpModelClient(new Handler(_ => { calls++; return Task.FromResult(Json("{}")); }));
        await Assert.ThrowsAsync<IOException>(() => client.ChatAsync(Profile with { Allowed = false }, null, "Rules", "Synthetic transcript"));
        Assert.Equal(0, calls);
    }
    [Fact] public async Task SummaryUsesConfiguredEndpointModelAndKey()
    {
        using var client = new HttpModelClient(new Handler(async request =>
        {
            Assert.Equal("/v1/chat/completions", request.RequestUri!.AbsolutePath);
            Assert.Equal("Bearer synthetic-key", request.Headers.Authorization!.ToString());
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync());
            Assert.Equal("test", body.RootElement.GetProperty("model").GetString());
            Assert.Equal("Synthetic transcript", body.RootElement.GetProperty("messages")[1].GetProperty("content").GetString());
            return Json("""{"choices":[{"finish_reason":"stop","message":{"content":"Synthetic summary"}}]}""");
        }));
        Assert.Equal("Synthetic summary", await client.ChatAsync(Profile, "synthetic-key", "Rules", "Synthetic transcript"));
    }
    [Fact] public async Task ModelDiscoveryDoesNotNeedASelectedModel()
    {
        using var client = new HttpModelClient(new Handler(_ => Task.FromResult(Json("""{"data":[{"id":"b"},{"id":"a"}]}"""))));
        Assert.Equal(new[] { "a", "b" }, await client.ModelsAsync(Profile with { Model = "" }, null));
    }
    [Fact] public async Task HttpErrorsDoNotExposeProviderBody()
    {
        using var client = new HttpModelClient(new Handler(_ => Task.FromResult(Json("synthetic secret and transcript", HttpStatusCode.Unauthorized))));
        var error = await Assert.ThrowsAsync<IOException>(() => client.ChatAsync(Profile, null, "", ""));
        Assert.Contains("401", error.Message); Assert.DoesNotContain("synthetic secret", error.Message);
    }
    [Fact] public async Task TruncatedSummaryIsRejected()
    {
        using var client = new HttpModelClient(new Handler(_ => Task.FromResult(Json("""{"choices":[{"finish_reason":"length","message":{"content":"Partial"}}]}"""))));
        await Assert.ThrowsAsync<IOException>(() => client.ChatAsync(Profile, null, "", ""));
    }
    [Fact] public void TranscriptionOffsetsAndInvalidTimestamps()
    {
        using var json = JsonDocument.Parse("""{"segments":[{"start":1,"end":2,"text":"สวัสดี"}]}""");
        var line = Assert.Single(HttpModelClient.ParseLines(json.RootElement, 180, 10)); Assert.Equal(181, line.Start); Assert.Equal(182, line.End);
        using var bad = JsonDocument.Parse("""{"segments":[{"start":-1,"end":2,"text":"Bad"}]}""");
        Assert.Throws<IOException>(() => HttpModelClient.ParseLines(bad.RootElement, 0, 10));
        using var coarse = JsonDocument.Parse("""{"text":"Hello"}""");
        Assert.Equal(25, Assert.Single(HttpModelClient.ParseLines(coarse.RootElement, 20, 5)).End);
        Assert.Throws<IOException>(() => HttpModelClient.ParseLines(coarse.RootElement, 20, 5, true));
    }
    [Fact] public async Task AudioMultipartKeepsFileNameGeneric()
    {
        using var client = new HttpModelClient(new Handler(async request =>
        {
            Assert.Equal("/v1/audio/transcriptions", request.RequestUri!.AbsolutePath);
            var body = await request.Content!.ReadAsStringAsync();
            Assert.Contains("audio.wav", body); Assert.Contains("verbose_json", body); Assert.Contains("th", body);
            return Json("""{"segments":[{"start":0,"end":1,"text":"Fixture"}]}""");
        }));
        Assert.Single(await client.TranscribeAsync(Profile, null, Encoding.UTF8.GetBytes("Synthetic fixture"), "th", 0, 1));
    }
    [Fact] public void RemoteSummaryModelRoundTrips()
    {
        var model = SummaryModel.Parse("remote:org/model:tag");
        Assert.Equal("org/model:tag", model.Name); Assert.Equal("remote:org/model:tag", model.RawValue);
    }
}
