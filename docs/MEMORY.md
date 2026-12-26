# Use Markdown or Obsidian with Minutes

Available in Minutes 1.4.0 for macOS and Windows.

## Choose a folder

1. Open **AI Setup → Memory · Markdown & Obsidian → Choose folder**. Pick an existing folder of Markdown notes or a dedicated subfolder in your Obsidian vault. Choose the folder containing the notes you need. Minutes lists only the top level.
2. If you want a copy of each new summary, enable **Automatically save non-confidential summaries here**. Choose **Done**. You can also read notes with export switched off.
3. Generate a summary. Look for `Minutes-<meeting ID>.md` in the folder. If your vault syncs, anyone who can access the folder may see the copy.

## Continue a previous discussion

1. On your next call, open **Live Assist**. Check the selected AI provider.
2. In **Memory**, pick a previous summary by date and title or choose an existing note such as `Roadmap.md` or `MEMORY.md`. The default is **Off** for every new session.
3. Choose **Start Live Assist** and speak or type your question. For example, if the note says “The December load test reached 735 requests per second,” ask “What throughput did we measure in December?”

Minutes lists filenames and local meeting titles. It reads the selected file when you start and sends up to 2,000 characters with each live request. Cloud providers receive that text, which can appear in generated answers and live notes. Put key facts first. Check the content for sensitive information and review suggestions before using them. Close and reopen the panel to change the note or reload an edited file.

## What stays in the folder

- Minutes copies the summary, including its title, date and provider label. It skips confidential meetings even if you choose to summarise them. No bulk import runs. The connector does not copy recordings, transcripts, attachments or private notes.
- Regenerating a summary replaces its generated copy. Keep your edits in a separate note. Minutes leaves existing personal notes unchanged.
- An exported summary is available to Live Assist only while the source meeting is present in the current local workspace, completed and non-confidential. An export copied to another computer without the original meeting remains readable in a Markdown editor.
- **Disconnect** stops future exports. Close Live Assist to end the session. Deleting a meeting or marking it confidential later does not remove prior copies. Remove those separately, including synced copies when appropriate.

Use regular UTF-8 Markdown files up to 1 MiB. Hidden files, symbolic links, nested folders and meeting folders containing `meta.json` are excluded from selection. If a summary export fails, check folder permissions and filename conflicts, then regenerate the summary. If a note is unavailable, select **Off** to start without it.
