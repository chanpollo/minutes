# API and remote models

These settings are available in Minutes 1.3.0. For browser sign-in, see [AI Setup](AI_SETUP.md).

Transcription and summarisation can use different engines. Local Whisper and the existing CLI/local summary providers remain available and unchanged by default.

| Task | Choices | What leaves the computer when API/Remote is selected |
|---|---|---|
| Transcription (ASR) | Local Whisper, API, Remote | Audio chunks, selected language and model ID |
| Summary | Claude Code, Codex, Antigravity, local Ollama, API, Remote, Off | Transcript and meeting context, such as the title, calendar attendees/events and frame references included in the summary prompt |

API and Remote both use OpenAI-compatible HTTP endpoints. API is intended for a hosted service; Remote is a separate connection profile for your own server. They do not run commands over SSH. A remote Ollama server can use its OpenAI-compatible `/v1` interface for summaries; an ASR server must expose the transcription API described below. Native Anthropic/Gemini APIs require separate adapters and cannot be used just by changing the base URL.

## Configure a connection

On macOS open **Settings → API & Remote**. Choose the transcription engine there; choose the summary provider in **Settings → Summary**. On Windows open **Settings**, choose the transcription/summary provider, and configure the corresponding connection in **API & Remote**.

Four independent profiles are available:

- `asr-api`: hosted transcription.
- `asr-remote`: transcription on your server.
- `summary-api`: hosted summaries.
- `summary-remote`: summaries on your server.

For each profile:

1. Enter the **base URL**, including `/v1` if required. The client appends `/models`, `/chat/completions` or `/audio/transcriptions`. Do not enter the full operation URL, a key in the URL, a query string or a URL containing a username/password.
2. Enter the **model ID** expected by that server, or use **Load Models** when the server supports discovery. Model IDs are free text; model listing is optional and may not be implemented by every server.
3. Enter an **API key** if the server requires one. Leave it blank to retain the saved key for that exact URL. Delete it with **Delete Saved Key**. A key is never reused automatically for a different URL.
4. Enable the relevant permission: **audio uploads** for ASR, or **transcripts and meeting context** for summaries. Changing the endpoint resets that permission.
5. Save the connection (Save Connection on Mac; Save in the Windows Settings dialog).

HTTPS is required except for literal localhost/loopback addresses. For an HTTP-only server on another machine, put it behind TLS or expose it through a localhost tunnel you manage. Redirects are rejected so keys and meeting data cannot be forwarded to another destination by a redirect response. Private-server authentication can be omitted when the endpoint intentionally has none; use a key when your server requires it.

Keys are stored in macOS Keychain or encrypted with Windows DPAPI for the current Windows user. They are separate from ordinary settings and meeting files. Model requests do not use browser cookies. Error bodies from providers are not saved as transcript/summary errors because they may echo input or credentials. Hosted APIs can incur charges and have their own retention policies. A CLI subscription login is not an API key.

## Transcription compatibility

The server must implement `POST /audio/transcriptions` with multipart form fields:

- `file`: WAV audio, with the generic filename `audio.wav`.
- `model`: the configured model ID.
- `language`: `th` or `en`, omitted for automatic language detection.
- `response_format`: `verbose_json` by default, or `json` when timestamped segments are disabled.

For timestamped output, return `segments` with numeric `start`, `end` and string `text`. Times must be relative to the submitted chunk. The app validates and shifts them onto the meeting timeline. JSON text-only output (`{"text":"..."}`) requires turning timestamped segments off. It uses a single timestamp range per chunk, not word-level or phrase-level alignment, and disables within-track speaker separation to avoid assigning an entire chunk to one speaker.

Audio is split into chunks of at most three minutes and reduced further at higher sample rates/channel counts to keep each WAV under the upload limit. Each request is below 24 MB. Model-specific limits and response formats still apply; choose a compatible model and turn off verbose timestamps when a model only accepts JSON text. Test with a short synthetic recording first.

The mic and call tracks are sent separately. Local speaker separation is retained for timestamped ASR when its models are installed. Remote ASR does not require the local Whisper model, and repeated-phrase repair does not make extra paid ASR calls. Remote transcription requires valid meeting metadata; legacy recordings without it must use Local. Confidential meetings cannot upload audio for transcription; select Local for those. Changing the destination permission or marking the meeting confidential stops subsequent chunk uploads. A request already sent cannot be recalled.

## Summary compatibility

The server must implement `POST /chat/completions`, accepting a model ID, system/user messages and `stream:false`. It must return text at `choices[0].message.content`. Truncated (`finish_reason:length`), empty and unsupported responses are rejected instead of being saved as complete summaries. Tool calling, structured content blocks and the Responses API are not implemented by this adapter.

Existing confidential-meeting summary restrictions remain in place. An explicit per-meeting override follows the existing summary flow. Model discovery sends only an authenticated `GET /models` request, with no meeting content. API settings are global device settings, not credentials synced with a meeting workspace.

## Verification

Automated tests use synthetic requests and responses; they do not send recordings or credentials to a hosted provider. They cover endpoint validation, consent before transport, request fields, model discovery, summary truncation, timestamp offsets, text-only output and confidential ASR blocking. A real provider/server must be checked with synthetic data and its own API key before claiming interoperability with that specific deployment. Windows core tests are portable; a WinUI build and UI validation still require Windows.
