# Teams microphone compatibility (macOS 1.1.1)

Minutes 1.1.1 records raw microphone input and leaves echo cancellation and other call processing to Teams. It does not enable Apple's voice processing or restart the microphone just because the output changes between speakers and headphones. Actual input configuration changes are coalesced and handled on a serial queue. A failed recovery stops the recording and preserves captured audio, with an error shown in Minutes.

The reported symptom was that participants stopped hearing the Mac user only while Minutes recorded a Teams call using built-in microphone and speakers. The earlier code enabled voice processing for speakers. This release removes that path; it does not claim a hardware-specific root cause was conclusively reproduced.

## Manual acceptance on the affected Mac

Use Teams' test-call feature if it is available, or a test meeting that you arrange yourself. Do not use a customer meeting as a test.

1. Select the built-in microphone and speakers in Teams. Confirm speech is heard with Minutes idle.
2. Start Record Voice in Minutes, speak a short test phrase, and confirm Teams still receives it. Repeat in Record Screen mode.
3. Stop and start Minutes recording several times. Teams audio must remain continuous.
4. Switch to headphones and back while recording. Confirm both Teams speech and Minutes' microphone meter recover. Test a microphone device change separately.
5. Stop recording and review a short test recording: both the microphone and call audio must be present, with aligned timing. Raw microphone audio may include more loudspeaker echo than earlier versions.
6. Verify Minutes' Mute Microphone only mutes its recorded track. Teams mute is controlled in Teams.

Automated tests cover restart coalescing, cancellation of a pending restart, preserving WAV audio after recovery fails, local recording mute, and retry after startup failure. These tests use a simulated input and synthetic samples; they do not replace the real Teams call checks above.
