namespace Minutes.Core;

// Only checks for metadata. Downloading and restarting remain user actions.
public sealed class UpdateReminder
{
    private DateTimeOffset nextCheck;
    public bool Checking { get; private set; }

    public async Task CheckAsync(DateTimeOffset now, Func<bool> canCheck, Func<Task<string?>> lookup, Action<string?> present)
    {
        if (Checking || now < nextCheck || !canCheck()) return;
        Checking = true;
        string? version;
        try { version = await lookup(); }
        catch (Exception)
        {
            // Leave the meeting status alone when offline. Manual checks still report errors.
            nextCheck = now.AddHours(1);
            return;
        }
        finally { Checking = false; }

        if (!canCheck()) return;
        nextCheck = now.AddDays(1);
        present(version);
    }
}
