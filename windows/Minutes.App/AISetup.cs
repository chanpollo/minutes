using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Minutes.Core;
using NAudio.Wave;
using System.Diagnostics;
using Windows.ApplicationModel.DataTransfer;

namespace Minutes.App;

public sealed partial class MainWindow
{
    private bool setupOpen;
    private async void Setup_Click(object sender, RoutedEventArgs e) => await ShowSetupAsync(false);

    private async Task ShowSetupAsync(bool first)
    {
        if (setupOpen || recorder.IsRecording || updating) return;
        setupOpen = true;
        using var lifetime = new CancellationTokenSource();
        var token = lifetime.Token;
        CancellationTokenSource? pending = null;
        WaveInEvent? microphone = null;
        var panel = new StackPanel { Spacing = 12, MaxWidth = 470 };
        TextBlock Label(string text)
        {
            var label = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap };
            panel.Children.Add(label);
            return label;
        }
        static Button ActionButton(Panel parent, string title, RoutedEventHandler action)
        {
            var button = new Button { Content = title };
            button.Click += action;
            parent.Children.Add(button);
            return button;
        }
        static void Browse(Uri uri) => Process.Start(new ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true });
        var dialog = new ContentDialog {
            Title = first ? "Welcome to Minutes" : "AI & recording setup",
            Content = new ScrollViewer { Content = panel }, PrimaryButtonText = first ? "Open Minutes" : "Done",
            CloseButtonText = first ? "Skip for now" : "Close", XamlRoot = Content.XamlRoot
        };
        if (first) { settings.SummaryProvider = "off"; settings.SummaryModel = ""; }
        Label("Record and transcribe on this PC. Choose where to summarise.");
        var selected = Label("");
        var automatic = new CheckBox { Content = "Summarise automatically except confidential meetings", IsChecked = settings.AutoSummarise };
        var feedback = new TextBlock { TextWrapping = TextWrapping.Wrap };
        var consent = new CheckBox { Content = "Allow sending this information for cloud summaries" };
        var choices = new StackPanel { Spacing = 8 };
        var login = new StackPanel { Spacing = 8, Visibility = Visibility.Collapsed };
        var vocabulary = new TextBox { Header = "Personal dictionary · local Whisper", PlaceholderText = "Jira, Kubernetes, rollback", Text = settings.PersonalDictionary, AcceptsReturn = true, MaxHeight = 90, TextWrapping = TextWrapping.Wrap };
        var speech = new TextBlock { TextWrapping = TextWrapping.Wrap };
        var micStatus = new TextBlock { TextWrapping = TextWrapping.Wrap };
        var meter = new ProgressBar { Minimum = 0, Maximum = 1, Visibility = Visibility.Collapsed };

        void ShowSelection()
        {
            dialog.CloseButtonText = first && settings.SummaryProvider == "off" ? "Skip for now" : "Close";
            selected.Text = settings.SummaryProvider == "off" ? "Transcript only" : "Selected · " + CurrentModel().Label;
            automatic.IsEnabled = settings.SummaryProvider != "off";
            if (!automatic.IsEnabled) automatic.IsChecked = false;
        }
        void Choose(string provider, string model)
        {
            settings.SummaryProvider = provider;
            settings.SummaryModel = model;
            settings.ProviderModels[provider] = model;
            if (provider == "off") settings.AutoSummarise = false;
            ShowSelection();
            settings.Save();
        }
        void Cancel()
        {
            pending?.Cancel();
            pending?.Dispose();
            pending = null;
            login.Children.Clear();
            login.Visibility = Visibility.Collapsed;
            choices.Visibility = Visibility.Visible;
            consent.IsEnabled = true;
            dialog.IsPrimaryButtonEnabled = true;
        }
        async Task Complete(string provider, BrowserAI service, BrowserAI.Account account, CancellationToken attempt)
        {
            attempt.ThrowIfCancellationRequested();
            await service.SaveAsync(account, attempt);
            if (attempt.IsCancellationRequested) return;
            if (account.Registration != null) settings.Registration = account.Registration;
            settings.AccountModels[provider] = account.Models;
            Choose(provider, account.Models[0]);
            feedback.Text = "Connected · " + CurrentModel().Label;
            if (provider == "chatgpt" && !settings.SeenChatGPTWelcome)
            {
                feedback.Text += "\nEligible requests use your ChatGPT plan or credits. Manage usage in ChatGPT settings.";
                settings.SeenChatGPTWelcome = true;
                settings.Save();
            }
            Cancel();
            ShowChoices();
            Activate();
        }
        async Task Connect(string provider)
        {
            if (consent.IsChecked != true) { feedback.Text = "Allow cloud summaries before signing in."; return; }
            Cancel();
            pending = CancellationTokenSource.CreateLinkedTokenSource(token);
            var attempt = pending.Token;
            var auth = new BrowserAI.Attempt(provider, settings.HostId, settings.Registration);
            choices.Visibility = Visibility.Collapsed;
            login.Visibility = Visibility.Visible;
            consent.IsEnabled = false;
            dialog.IsPrimaryButtonEnabled = false;
            feedback.Text = "";
            var info = new TextBlock { TextWrapping = TextWrapping.Wrap };
            login.Children.Add(info);
            void Open(Uri link)
            {
                var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
                login.Children.Add(row);
                void Launch()
                {
                    try { Browse(link); }
                    catch { feedback.Text = "Copy the link and open it in your browser."; }
                }
                ActionButton(row, "Open again", (_, _) => Launch());
                ActionButton(row, "Copy link", (_, _) => {
                    try { var data = new DataPackage(); data.SetText(link.AbsoluteUri); Clipboard.SetContent(data); }
                    catch { feedback.Text = "Clipboard unavailable. Retry."; }
                });
                ActionButton(row, "New link", async (_, _) => await Connect(provider));
                ActionButton(row, "Cancel", (_, _) => { Cancel(); feedback.Text = ""; });
                Launch();
            }
            void Failed(Exception error)
            {
                if (attempt.IsCancellationRequested) return;
                Cancel();
                feedback.Text = error is IOException && error.Message.StartsWith("ChatGPT plan", StringComparison.Ordinal)
                    ? error.Message : "Could not sign in. The link may have expired. Please retry.";
            }
            try
            {
                if (provider == "chatgpt")
                {
                    info.Text = "Approve ChatGPT plan usage in your browser. This window will update automatically.";
                    using var service = new BrowserAI(AppSettings.AccountStore(provider));
                    var result = await auth.ChatGPTAsync(service, Open, attempt);
                    await Complete(provider, service, result, attempt);
                    return;
                }
                info.Text = "Approve access in your browser. Paste the one-time code here within 10 minutes.";
                var code = new PasswordBox { PlaceholderText = "Authorization code" };
                login.Children.Add(code);
                var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
                login.Children.Add(actions);
                ActionButton(actions, "Paste", async (_, _) => {
                    try { code.Password = await Clipboard.GetContent().GetTextAsync(); }
                    catch { feedback.Text = "Paste the code manually."; }
                });
                ActionButton(actions, "Connect", async (_, _) => {
                    if (string.IsNullOrWhiteSpace(code.Password)) { feedback.Text = "Paste your authorization code first."; return; }
                    actions.IsHitTestVisible = false;
                    try
                    {
                        using var service = new BrowserAI(AppSettings.AccountStore(provider));
                        var value = code.Password;
                        code.Password = "";
                        feedback.Text = "Verifying your account…";
                        var result = await auth.OpenRouterAsync(service, value, attempt);
                        await Complete(provider, service, result, attempt);
                    }
                    catch (Exception error) { Failed(error); }
                });
                Open(auth.Link());
                await Task.Delay(TimeSpan.FromMinutes(10), attempt);
                Failed(new TimeoutException());
            }
            catch (Exception error) { Failed(error); }
        }

        bool SignedIn(string provider)
        {
            var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (provider == "ollama") return true;
            if (provider == "agy") return File.Exists(Path.Combine(home, ".gemini", "oauth_creds.json"));
            try
            {
                var file = provider == "claude" ? Path.Combine(home, ".claude.json") :
                    Path.Combine(Environment.GetEnvironmentVariable("CODEX_HOME") ?? Path.Combine(home, ".codex"), "auth.json");
                using var doc = System.Text.Json.JsonDocument.Parse(File.ReadAllBytes(file));
                return doc.RootElement.TryGetProperty(provider == "claude" ? "oauthAccount" : "tokens", out var data)
                    && data.ValueKind == System.Text.Json.JsonValueKind.Object;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Text.Json.JsonException or InvalidOperationException) { return false; }
        }

        void ShowChoices()
        {
            choices.Children.Clear();
            foreach (var name in new[] { "chatgpt", "openrouter" })
            {
                var label = name == "chatgpt" ? "ChatGPT" : "OpenRouter";
                var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
                choices.Children.Add(buttons);
                if (settings.AccountModels.TryGetValue(name, out var models) && models.Length > 0)
                {
                    ActionButton(buttons, "Use " + label, (_, _) => Choose(name, settings.ProviderModels.GetValueOrDefault(name) ?? models[0]));
                    ActionButton(buttons, "Disconnect", async (_, _) => {
                        try
                        {
                            settings.AccountModels.Remove(name);
                            settings.ProviderModels.Remove(name);
                            if (settings.SummaryProvider == name) Choose("off", "");
                            settings.Save();
                            ShowChoices();
                            using var service = new BrowserAI(AppSettings.AccountStore(name));
                            await service.DisconnectAsync();
                            feedback.Text = "Disconnected on this PC.";
                        }
                        catch { feedback.Text = "Check access in your provider’s account settings."; }
                    });
                }
                else
                {
                    var button = ActionButton(buttons, "Continue with " + label, async (_, _) => await Connect(name));
                    button.IsEnabled = consent.IsChecked == true;
                }
            }
            foreach (var name in new[] { "claude", "codex", "agy", "ollama" }.Where(p => settings.FindTool(p) != null))
            {
                if (!SignedIn(name)) continue;
                var models = settings.Choices(name);
                if (name == "ollama" && models.Count == 0)
                {
                    ActionButton(choices, "Download offline AI · 1.9 GB", async (sender, _) => {
                        ((Button)sender).IsEnabled = false;
                        feedback.Text = "Downloading Qwen 2.5 3B…";
                        try
                        {
                            var result = await ToolProcess.RunAsync(settings.FindTool("ollama")!, ["pull", "qwen2.5:3b"], "",
                                AppSettings.Support, TimeSpan.FromHours(1), token);
                            if (token.IsCancellationRequested) return;
                            if (result.Status != 0 || !settings.Choices("ollama").Contains("qwen2.5:3b")) throw new IOException();
                            Choose("ollama", "qwen2.5:3b");
                            feedback.Text = "Offline AI ready.";
                            ShowChoices();
                        }
                        catch { feedback.Text = "Open Ollama and retry the download."; ((Button)sender).IsEnabled = true; }
                    });
                    continue;
                }
                ActionButton(choices, "Use installed " + name, (_, _) => Choose(name, settings.ProviderModels.GetValueOrDefault(name) ?? models.FirstOrDefault() ?? ""));
            }
            if (settings.FindTool("ollama") == null)
                ActionButton(choices, "Get Ollama for offline AI", (_, _) => {
                    try { Browse(new Uri("https://ollama.com/download/windows")); }
                    catch { feedback.Text = "Visit ollama.com/download/windows"; }
                });
            ActionButton(choices, "Check this PC again", (_, _) => ShowChoices());
            ActionButton(choices, "Transcript only", (_, _) => Choose("off", ""));
        }

        try
        {
            Label("Cloud summaries send transcripts and meeting context to your provider. ChatGPT uses eligible plan usage or credits. OpenRouter uses your credits and routes requests to model providers.");
            panel.Children.Add(consent);
            consent.Click += (_, _) => ShowChoices();
            panel.Children.Add(choices);
            panel.Children.Add(login);
            panel.Children.Add(feedback);
            panel.Children.Add(automatic);
            ShowSelection();
            ShowChoices();
            panel.Children.Add(new Microsoft.UI.Xaml.Shapes.Rectangle { Height = 1, Opacity = .2, Fill = selected.Foreground });
            panel.Children.Add(speech);
            var models = new ModelStore(Path.Combine(AppSettings.Support, "models"));
            speech.Text = ModelStore.All.Where(m => settings.SeparateSpeakers || m.Transcription).All(models.Present)
                ? "Speech models ready" : "Minutes downloads speech models automatically at startup.";
            ActionButton(panel, "Test microphone · 5 seconds", async (sender, _) => {
                var button = (Button)sender;
                button.IsEnabled = false;
                meter.Visibility = Visibility.Visible;
                try
                {
                    microphone = new WaveInEvent { WaveFormat = new WaveFormat(16000, 16, 1) };
                    double highest = 0;
                    microphone.DataAvailable += (_, e) => {
                        double peak = 0;
                        for (int i = 0; i + 1 < e.BytesRecorded; i += 2)
                            peak = Math.Max(peak, Math.Abs(BitConverter.ToInt16(e.Buffer, i) / 32768d));
                        DispatcherQueue.TryEnqueue(() => { if (!token.IsCancellationRequested) { highest = Math.Max(highest, peak); meter.Value = Math.Min(1, peak * 6); } });
                    };
                    microphone.StartRecording();
                    micStatus.Text = "Speak now. No audio is saved.";
                    await Task.Delay(5000, token);
                    micStatus.Text = highest > .01 ? "Microphone signal detected." : "Very quiet. Check your input or mute switch.";
                }
                catch (OperationCanceledException) { }
                catch { micStatus.Text = "Check Windows microphone access and your input device."; }
                finally { microphone?.Dispose(); microphone = null; meter.Visibility = Visibility.Collapsed; button.IsEnabled = true; }
            });
            panel.Children.Add(meter);
            panel.Children.Add(micStatus);
            panel.Children.Add(vocabulary);
            Label("Separate terms with commas. Local Whisper uses the first 400 bytes as spelling hints.");
            Label("Memory · Markdown & Obsidian");
            Label("Choose a folder with Markdown notes. In Live Assist, pick a note or a previous summary to share for one call.");
            var memory = Label(settings.MemoryFolder);
            var export = new CheckBox { Content = "Automatically save non-confidential summaries here", IsChecked = settings.MemoryExport, IsEnabled = memory.Text.Length > 0 };
            void SetFolder(string path)
            {
                if (memory.Text != path) export.IsChecked = false;
                memory.Text = path;
                export.IsEnabled = path.Length > 0;
            }
            ActionButton(panel, "Choose folder…", async (_, _) =>
            {
                try
                {
                    var picker = new Windows.Storage.Pickers.FolderPicker();
                    picker.FileTypeFilter.Add("*");
                    WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(this));
                    if (await picker.PickSingleFolderAsync() is { } folder) SetFolder(folder.Path);
                }
                catch { feedback.Text = "Unable to select the memory folder."; }
            });
            ActionButton(panel, "Disconnect", (_, _) => SetFolder(""));
            panel.Children.Add(export);
            Label("One Markdown file per meeting. Synced folders may share it. Disconnecting leaves existing copies in place.");
            var result = await dialog.ShowAsync();
            if (result == ContentDialogResult.Primary)
            {
                settings.MemoryFolder = memory.Text;
                settings.MemoryExport = export.IsEnabled && export.IsChecked == true;
                settings.PersonalDictionary = vocabulary.Text;
                settings.AutoSummarise = automatic.IsChecked == true && settings.SummaryProvider != "off";
            }
            settings.Save();
        }
        catch { Status.Message = "Unable to finish setup. Retry from AI Setup."; }
        finally
        {
            lifetime.Cancel();
            Cancel();
            microphone?.Dispose();
            microphone = null;
            setupOpen = false;
        }
    }
}
