# Minutes 1.4.0 · AI Setup and Live Assist

## Your first recording

1. Open Minutes. On a new installation, choose a summary provider in **AI Setup**. To return later, open **Settings → Summary → AI & recording setup** on Mac or **AI Setup** in the Windows toolbar.
2. To use a cloud provider, review the data notice and enable cloud summaries. Choose the provider and follow the steps below. To record without a provider, select **Transcript only**.
3. Choose **Test microphone**. Speak for five seconds and check the input meter. This test saves no recording. Grant microphone permission if prompted. Screen capture is optional for voice recordings.
4. Add names or technical terms in **Personal dictionary**, separated by commas. Local Whisper uses a short spelling hint, limited to 400 UTF-8 bytes. Long lists may be shortened. For Thai meetings, choose Thai as the spoken language. When the dictionary is empty, Thai Live Assist can select a short list of software terms based on your interview topics or slide notes. Personal vocabulary takes priority.
5. Finish setup and wait for the local speech models to download. Use **Download Speech Models** to retry. Record a short test with permission from everyone involved.

## Connect a provider

- **Continue with ChatGPT** opens the default browser. Approve plan usage and return to Minutes on the same computer. The browser replies to a temporary loopback listener. A successful identity login alone does not enable summaries. This integration requires a [supported ChatGPT plan and permission](https://developers.openai.com/siwc/token-sharing-open-source). Manage plan usage in ChatGPT settings.
- **Continue with OpenRouter** opens the consent page. Approve access, copy the single-use authorization code and paste it into Minutes. Select **Connect**. If the code expires, create a new link. [OpenRouter OAuth](https://openrouter.ai/docs/guides/overview/auth/oauth) creates a user-controlled key. The default model is OpenRouter Auto. Requests use your credits and may be routed to different model providers.
- **Installed tools** remain available. For offline summaries, install Ollama and a local model. If Ollama is present without a model, setup can download Qwen 2.5 3B. A download requires internet access. Choose a local model for offline use.
- **API or Remote** uses [separate connection settings](HTTP_MODELS.md) for transcription and summaries. Browser sign-in does not configure audio uploads.

Use **Copy link** if a browser fails to open. Keep authorization codes private. Minutes stores browser credentials in macOS Keychain or Windows user-scoped DPAPI storage. **Disconnect** removes local access. Review grants and revoke keys in your provider account if needed.

Use [a Markdown or Obsidian folder](MEMORY.md) to export summaries and bring a previous discussion into Live Assist.

## Get help during a call

When recording starts, a small **Live Assist** window appears near the bottom right of your screen. It floats above the call without taking keyboard focus. It appears once per recording, including calls recorded automatically. Transcript-only mode and confidential meetings skip the invitation.

Choose how you are participating before starting.

| Mode | What to add | What appears first |
| --- | --- | --- |
| Meeting | No preparation needed | A draft reply to the latest question |
| Interviewer | Role and topics to explore, optionally including confirmed facts about the team | One follow-up about the candidate’s example, or a draft answer when they ask you a question |
| Presenter | Relevant slide text, numbers, units and limits | A short spoken answer to an audience question |

Paste up to 2,000 characters in the optional reference field. Minutes does not read the slide deck. Switching roles before starting clears the field. Close and reopen the panel to change roles during a recording. Live Assist does not save the reference field to the meeting. Your provider receives the reference with each live request and its contents may appear in generated text. Avoid personal details you do not need.

Review the model and choose **Start Live Assist** to expand the window for this recording. No live transcript or notes go to the model until you choose Start. Choose **Not now** to dismiss the invitation. You can reopen it from the Mac menu bar or the Windows toolbar while recording.

- Live Assist uses a faster Whisper decoding pass. The full transcript after recording uses the normal decoding settings and can differ from the live text.
- The first pass covers up to the latest minute. Minutes uses local Whisper on short audio windows from the existing recording. Temporary clips are removed after processing. No second microphone capture is started.
- The selected summary provider receives recent speech as text, earlier notes and any question you submit. After each response, the next check starts in about 4 seconds for Interviewer and Presenter, or 15 seconds for Meeting. This is a scheduling interval. Recognition and generation take additional time. Processing time depends on the computer and provider. Slow responses can leave gaps. Each cloud request can use credits.
- Read the suggestion above **Live summary**. Choose **Suggest now** to revisit recent speech, even right after an update. Type a question first if the audio was unclear. The assistant can misidentify speakers, especially with a shared microphone. Check names, numbers and dates before speaking. Interviewer offers conversation prompts only and may use a standard follow-up if the model answers on behalf of the candidate. Minutes never sends a reply into the meeting.
- If you share your desktop, other people may see the panel. Share only the relevant application window.
- Choose **Stop assist** or close the window to clear the live panel and keep recording. Ending or discarding a recording stops live assistance. The normal post-meeting transcript and summary are generated separately.

Live Assist is unavailable for meetings marked confidential. Mark sensitive meetings before starting assistance. Stopping cannot recall data already sent. Keep cloud summaries and remote transcription off when meeting policy requires local processing.
