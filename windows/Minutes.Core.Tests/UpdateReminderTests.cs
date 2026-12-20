using Minutes.Core;
using Xunit;

namespace Minutes.Core.Tests;

public sealed class UpdateReminderTests
{
    private static readonly DateTimeOffset Start = DateTimeOffset.UnixEpoch;

    [Fact]
    public async Task ChecksWhenEligibleAndRemindsAtMostOnceADay()
    {
        var reminder = new UpdateReminder();
        var calls = 0;
        var shown = new List<string?>();
        Task<string?> Lookup() { calls++; return Task.FromResult<string?>("1.2.0"); }
        await reminder.CheckAsync(Start, () => false, Lookup, shown.Add);
        Assert.Equal(0, calls);
        await reminder.CheckAsync(Start, () => true, Lookup, shown.Add);
        await reminder.CheckAsync(Start.AddHours(23), () => true, Lookup, shown.Add);
        Assert.Equal("1.2.0", Assert.Single(shown));
        Assert.Equal(1, calls);
        await reminder.CheckAsync(Start.AddDays(1), () => true, () => Task.FromResult<string?>(null), shown.Add);
        Assert.Null(shown[1]);
    }

    [Fact]
    public async Task ACallStartingDuringTheLookupDefersTheNotice()
    {
        var reminder = new UpdateReminder();
        var pending = new TaskCompletionSource<string?>();
        var idle = true;
        var shown = new List<string?>();
        var first = reminder.CheckAsync(Start, () => idle, () => pending.Task, shown.Add);
        Assert.True(reminder.Checking);
        await reminder.CheckAsync(Start, () => idle, () => Task.FromResult<string?>("duplicate"), shown.Add);
        idle = false;
        pending.SetResult("1.2.0");
        await first;
        Assert.False(reminder.Checking);
        Assert.Empty(shown);
        await reminder.CheckAsync(Start.AddMinutes(15), () => true, () => pending.Task, shown.Add);
        Assert.Equal("1.2.0", Assert.Single(shown));
    }

    [Fact]
    public async Task NetworkFailureRetriesLaterWithoutShowingAnError()
    {
        var reminder = new UpdateReminder();
        var shown = new List<string?>();
        await reminder.CheckAsync(Start, () => true, () => throw new HttpRequestException(), shown.Add);
        Assert.False(reminder.Checking);
        await reminder.CheckAsync(Start.AddMinutes(15), () => true, () => Task.FromResult<string?>("early"), shown.Add);
        Assert.Empty(shown);
        await reminder.CheckAsync(Start.AddHours(1), () => true, () => Task.FromResult<string?>("1.2.0"), shown.Add);
        Assert.Equal("1.2.0", Assert.Single(shown));
    }
}
