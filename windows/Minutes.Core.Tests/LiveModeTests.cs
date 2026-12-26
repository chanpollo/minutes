using Minutes.Core;
using Xunit;

namespace Minutes.Core.Tests;

public class LiveModeTests
{
    [Fact]
    public void InterviewAnchorsFollowUpToCandidateStatement()
    {
        const string speech = "[7s] Others: I cut latency by half";
        var input = LiveUpdate.Input("", speech, "", LiveMode.Interviewer, "Backend role");
        Assert.Contains("Backend role", input);
        Assert.DoesNotContain("Backend role", LiveUpdate.Input("", speech, reference: "Backend role"));
        Assert.Contains("ผู้สัมภาษณ์", LiveUpdate.Prompt("thai", LiveMode.Interviewer));
        var draft = LiveUpdate.Parse("""{"summary":"Latency improved","question":"paraphrase","reply":"How did you measure latency? And how fast? ?"}""",
            speech, mode: LiveMode.Interviewer);
        Assert.Equal("I cut latency by half", draft.Question);
        Assert.Equal("How did you measure latency?", draft.Reply);
    }

    [Fact]
    public void InterviewerDoesNotAnswerForCandidate()
    {
        const string statement = "[3s] Others: ผมปรับระบบค้นหาให้ทำงานเร็วขึ้นสองเท่าครับ";
        Assert.True(LiveUpdate.NeedsDraft(LiveMode.Interviewer, statement, ""));
        Assert.False(LiveUpdate.NeedsDraft(LiveMode.Interviewer, statement + "\n[8s] Mic: How?", ""));
        var draft = LiveUpdate.Parse("""{"summary":"ค้นหาเร็วขึ้น","question":"ผมปรับระบบค้นหา","reply":"ผมวัดผลด้วยการจับเวลา"}""",
            statement, mode: LiveMode.Interviewer, language: "thai");
        Assert.True(LiveUpdate.IsQuestion(draft.Reply));
        Assert.DoesNotContain("ผมวัดผล", draft.Reply);
        var candidate = LiveUpdate.Parse("""{"summary":"ทีม","question":"ทีมมีกี่คนครับ","reply":"ทีมมี 5 คนครับ"}""",
            "[9s] Others: ทีมมีกี่คนครับ", mode: LiveMode.Interviewer, language: "thai");
        Assert.Equal("ทีมมี 5 คนครับ", candidate.Reply);
    }

    [Fact]
    public void PresenterUsesBoundedSlideNotesAndTypedQuestion()
    {
        var input = LiveUpdate.Input("", "", "How much?", LiveMode.Presenter, new string('A', 2000) + "OVERFLOW");
        Assert.DoesNotContain("OVERFLOW", input);
        Assert.EndsWith("How much?", input);
        Assert.Contains("audience", LiveUpdate.Prompt("english", LiveMode.Presenter));
        Assert.True(LiveUpdate.IntervalSeconds(LiveMode.Presenter) < LiveUpdate.IntervalSeconds(LiveMode.Meeting));
        Assert.True(LiveUpdate.IntervalSeconds(LiveMode.Interviewer) < LiveUpdate.IntervalSeconds(LiveMode.Meeting));
    }

    [Fact]
    public void CompactDraftUsesSpokenWordsAndManualOverride()
    {
        const string speech = "[2s] Others: How many requests?\n[3s] Mic: Let me check.";
        const string json = """{"summary":"Capacity","reply":"850 per second."}""";
        var draft = LiveUpdate.Parse(json, speech, mode: LiveMode.Presenter, compact: true);
        Assert.Equal("How many requests?", draft.Question);
        Assert.Equal("850 per second.", draft.Reply);
        Assert.Equal("Rate?", LiveUpdate.Parse(json, speech, "Rate?", LiveMode.Presenter, compact: true).Question);
        Assert.Throws<KeyNotFoundException>(() => LiveUpdate.Parse(json, speech));
    }

    [Fact]
    public void TechnicalHintsAreBoundedAndPrivate()
    {
        const string reference = "นักพัฒนา private slide";
        var hint = PersonalDictionary.SpeechHint("", "th", reference);
        Assert.Contains("เซิร์ฟเวอร์", hint);
        Assert.DoesNotContain("private slide", hint);
        Assert.Null(PersonalDictionary.SpeechHint("", "en", reference));
        Assert.Null(PersonalDictionary.SpeechHint("", "th", "Finance"));
        Assert.Equal("Meeting vocabulary MyProduct", PersonalDictionary.SpeechHint("MyProduct", "th", reference));
    }
}
