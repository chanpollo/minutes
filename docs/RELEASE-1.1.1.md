# Minutes 1.1.1 — macOS microphone compatibility

## Changes

- Minutes records raw microphone input on Mac and no longer enables Apple's voice processing when using speakers. This avoids the processing path associated with the report that Teams participants could not hear the user while Minutes recorded.
- Device configuration changes are coalesced, capture restarts are serialized, and stopping recording cancels pending restarts.
- If the microphone cannot reconnect, Minutes stops recording, preserves captured audio and shows an error instead of silently continuing.
- Windows is rebuilt as 1.1.1 for the shared stable release/update feed; Windows audio behavior is unchanged.

Raw microphone recordings may contain more speaker echo. The existing transcript cleanup remains in place. [Teams acceptance checklist](https://github.com/chanpollo/minutes/blob/main/docs/TEAMS_AUDIO.md).

## Install or update

| Platform | Download |
|---|---|
| macOS 14.2+, Intel or Apple silicon | [Minutes-1.1.1.dmg](https://github.com/chanpollo/minutes/releases/download/v1.1.1/Minutes-1.1.1.dmg) |
| Windows 10/11 x64 | [Minutes-win-Setup.exe](https://github.com/chanpollo/minutes/releases/download/v1.1.1/Minutes-win-Setup.exe) |
| Windows portable | [Minutes-win-Portable.zip](https://github.com/chanpollo/minutes/releases/download/v1.1.1/Minutes-win-Portable.zip) |

Users on 1.1.0 can choose Check for Updates in the app. Finish recording and processing before installing. Users on 1.0.0 or earlier must quit the old app and install this release manually once. Existing workspaces and speech models remain separate from the app installation.

The `.nupkg` and feed files are for the updater. The Mac build is signed but not notarised; initial installation may require Privacy & Security → Open Anyway. Windows packages remain unsigned.

## Validation boundaries

Mac automated tests: 19 passed (baseline: 14), including five synthetic microphone lifecycle regression tests. Windows portable tests: 147 passed at baseline; the release Windows CI separately validates the build, packaging and updater fixture before publication. The source and package checks do not replace an actual Teams call: the built-in mic/speaker scenario has not been reproduced end-to-end with a remote participant in this release session.

This patch excludes the unfinished API/Remote provider work and the separate title-layout fix.
