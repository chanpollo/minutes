using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Minutes.Core;
using System.Runtime.InteropServices;
using Windows.Graphics;

namespace Minutes.App;

public sealed partial class LiveAssistWindow : Window
{
    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(nint hwnd);

    internal LiveAssistWindow(string provider, Action start, Func<string, Task> suggest)
    {
        InitializeComponent();
        Title = "Minutes · Live Assist";
        Provider.Text = provider;
        Role.ItemsSource = Enum.GetNames<LiveMode>();
        Role.SelectedIndex = 0;
        UpdateMode();
        Role.SelectionChanged += (_, _) => { UpdateMode(); ResizePanel(false); };
        StartButton.Click += (_, _) => start();
        LiveRefresh.Click += async (_, _) => await suggest(LiveAsk.Text.Trim());
    }

    internal LiveMode Mode => (LiveMode)Role.SelectedIndex;
    internal string Reference => Mode == LiveMode.Meeting ? "" : ReferenceNotes.Text.Trim();

    private void UpdateMode()
    {
        var interview = Mode == LiveMode.Interviewer;
        ReferenceNotes.Text = "";
        ReferenceNotes.Visibility = RoleHelp.Visibility = Mode == LiveMode.Meeting ? Visibility.Collapsed : Visibility.Visible;
        RoleHelp.Text = interview ? "Get a follow-up or answer a candidate’s question." : "Answer audience questions using your slide notes.";
        ReferenceNotes.PlaceholderText = interview ? "Optional role and interview topics" : "Paste slide facts or figures (optional)";
        Notice.Text = $"Starting shares recent transcript text and notes with this model. Checks resume {LiveUpdate.IntervalSeconds(Mode)}s after each reply. Fees may apply.";
        RoleTitle.Text = Mode.ToString();
        DraftHeading.Text = Mode switch { LiveMode.Interviewer => "Next question or reply", LiveMode.Presenter => "Answer to audience", _ => "Suggested reply" };
        LiveAsk.PlaceholderText = interview ? "Type the candidate’s question" : "Type a question or use the latest speech";
    }

    internal void Present(bool automatic)
    {
        var presenter = (OverlappedPresenter)AppWindow.Presenter;
        presenter.IsAlwaysOnTop = true;
        presenter.IsMaximizable = false;
        presenter.IsMinimizable = false;
        AppWindow.IsShownInSwitchers = false;
        ResizePanel(false);
        if (automatic) AppWindow.Show(false);
        else Activate();
    }

    private void ResizePanel(bool expanded)
    {
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest).WorkArea;
        var scale = GetDpiForWindow(WinRT.Interop.WindowNative.GetWindowHandle(this)) / 96.0;
        int Pixels(int dips) => (int)Math.Round(dips * scale);
        var width = Math.Min(area.Width, Pixels(expanded ? 430 : 400));
        var height = Math.Min(area.Height, Pixels(expanded ? 540 : Mode == LiveMode.Meeting ? 344 : 474));
        var right = AppWindow.IsVisible ? AppWindow.Position.X + AppWindow.Size.Width : area.X + area.Width - Pixels(18);
        var bottom = AppWindow.IsVisible ? AppWindow.Position.Y + AppWindow.Size.Height : area.Y + area.Height - Pixels(18);
        AppWindow.MoveAndResize(new RectInt32(
            Math.Clamp(right - width, area.X, area.X + area.Width - width),
            Math.Clamp(bottom - height, area.Y, area.Y + area.Height - height), width, height));
    }

    internal void Expand()
    {
        ResizePanel(true);
        Invitation.Visibility = Visibility.Collapsed;
        LiveRail.Visibility = Visibility.Visible;
        LiveStatus.Text = Provider.Text;
    }

    internal bool Ready { get => LiveRefresh.IsEnabled; set => LiveRefresh.IsEnabled = value; }
    internal string Notes => LiveNotes.Text;
    internal string Status { set => LiveStatus.Text = value; }

    internal void ShowResult(LiveUpdate output, string manual)
    {
        if (manual.Length > 0 && LiveAsk.Text.Trim() == manual) LiveAsk.Text = "";
        LiveNotes.Text = output.Summary;
        LiveQuestion.Text = output.Question;
        LiveReply.Text = output.Reply.Length == 0 ? "No draft yet. Type a question below." : output.Reply;
    }

    private void Dismiss_Click(object sender, RoutedEventArgs e) => Close();
}
