using Minutes.Core;
using NAudio.Wave;
using NAudio.Wave.SampleProviders;
using System.Globalization;

namespace Minutes.App;

public sealed class TranscriptionService(AppSettings settings)
{
    private static string Models => Path.Combine(AppSettings.Support, "models");
    private static string Tool(string name)
    {
        var path = Path.Combine(AppContext.BaseDirectory, "tools", name + ".exe"); return File.Exists(path) ? path : throw new IOException(name + " is missing from this installation");
    }
    private static double Seconds(string file) { using var reader = new AudioFileReader(file); return reader.TotalTime.TotalSeconds; }
    public async Task TranscribeAsync(string folder, IProgress<string>? progress = null, CancellationToken cancel = default,bool followRenames=true)
    {
        var meta = Workspace.ReadMeta(folder) ?? throw new IOException("Meeting metadata missing"); if (Workspace.IsNote(folder, meta)) return;
        var transcriptionProvider = settings.TranscriptionProvider;
        if (transcriptionProvider is not ("local" or "api" or "remote")) throw new IOException("Unknown transcription provider");
        var connection = transcriptionProvider == "local" ? ((HttpModelProfile Profile, string? Key)?)null : settings.Connection("asr-" + transcriptionProvider);
        if (connection is { } external) { external.Profile.Validate(); if (meta.Confidential == true) throw new IOException("Confidential meetings cannot be uploaded for transcription. Choose Local transcription."); }
        if (connection == null && !new ModelStore(Models).Present(ModelStore.All[1])) throw new IOException("Speech model missing; choose Download Speech Models in Settings");
        string Current()=>followRenames?new Workspace(settings.WorkspacePath).Find(meta.Id)?.Folder??folder:folder;
        var scratch = Path.Combine(AppSettings.Support, "transcription", Guid.NewGuid().ToString("N")); Directory.CreateDirectory(scratch);
        try
        {
            var perTrack = new List<IReadOnlyList<TranscriptLine>>(); var retries = new List<IReadOnlyList<(double From, double To)>>(); var audioPaths = new List<string>(); var names = new List<string>(); var duration = 0d;
            foreach (var (name, label) in new[] { ("me", "Me"), ("others", "Others") })
            {
                folder=Current();
                var source = new[] { ".flac", ".wav" }.Select(ext => Path.Combine(folder, name + ext)).FirstOrDefault(File.Exists); if (source == null) continue;
                var audio = Path.Combine(scratch, name + Path.GetExtension(source)); File.Copy(source, audio); var seconds = Seconds(audio); duration = Math.Max(duration, seconds); names.Add(label); audioPaths.Add(audio);
                if (seconds < 1) { perTrack.Add([]); retries.Add([]); continue; }
                progress?.Report("Transcribing " + label);
                IReadOnlyList<SpeakerSegment> segments = [];
                if (settings.SeparateSpeakers && connection?.Profile.Timestamped != false && (name == "others" || Modes.SeparatesMic(meta)) && ModelStore.All.Where(m => !m.Transcription).All(m => new ModelStore(Models).Present(m)))
                {
                    progress?.Report("Separating speakers · " + label);
                    var wav = audio; if (Path.GetExtension(audio) != ".wav") { wav = Path.Combine(scratch, name + ".wav"); using var read = new AudioFileReader(audio); WaveFileWriter.CreateWaveFile16(wav, read); }
                    var threads = Math.Min(4, Math.Max(1, Environment.ProcessorCount / 2));
                    var args = new[] { "--clustering.cluster-threshold=0.65", $"--segmentation.num-threads={threads}", $"--embedding.num-threads={threads}", "--segmentation.pyannote-model=" + Path.Combine(Models, ModelStore.All[2].File), "--embedding.model=" + Path.Combine(Models, ModelStore.All[3].File), wav };
                    var diarizer = Path.Combine(AppContext.BaseDirectory, "tools", "sherpa-onnx-offline-speaker-diarization.exe");
                    if (File.Exists(diarizer))
                    {
                        var result = await ToolProcess.RunAsync(diarizer, args, "", scratch, TimeSpan.FromHours(3), cancel);
                        if (result.Status == 0) segments = name == "me" ? Diarizer.Absorb(Diarizer.Parse(result.Output), 60, .03) : Diarizer.Absorb(Diarizer.Parse(result.Output));
                    }
                }
                var split = segments.Select(s => s.Speaker).Distinct().Count() > 1;
                var output = Path.Combine(scratch, name);
                if (connection is { } remote)
                {
                    var remoteLines = new List<TranscriptLine>();
                    using var reader = new AudioFileReader(audio);
                    var step = Math.Min(180, 20_000_000d / (reader.WaveFormat.SampleRate * reader.WaveFormat.Channels * 2));
                    using var client = new HttpModelClient();
                    for (var offset = 0d; offset < seconds; offset += step)
                    {
                        cancel.ThrowIfCancellationRequested();
                        var liveMeta = Workspace.ReadMeta(Current());
                        if (!Directory.Exists(Current()) || liveMeta == null || liveMeta.Confidential == true
                            || settings.TranscriptionProvider != transcriptionProvider
                            || settings.HttpModels.GetValueOrDefault("asr-" + transcriptionProvider) != remote.Profile)
                            throw new IOException("Remote transcription stopped: the meeting or connection permission changed.");
                        var chunkDuration = Math.Min(step, seconds - offset);
                        reader.Position = 0;
                        var range = new OffsetSampleProvider(reader) { SkipOver = TimeSpan.FromSeconds(offset), Take = TimeSpan.FromSeconds(chunkDuration) };
                        var chunk = Path.Combine(scratch, "upload.wav");
                        WaveFileWriter.CreateWaveFile16(chunk, range);
                        var chunkLines = await client.TranscribeAsync(remote.Profile, remote.Key, await File.ReadAllBytesAsync(chunk, cancel), settings.SpeechLanguage, offset, chunkDuration, cancel);
                        remoteLines.AddRange(split ? chunkLines.Select(l => l with { Voice = Diarizer.SpeakerAt(l.Start, segments, double.PositiveInfinity) }) : chunkLines);
                    }
                    perTrack.Add(TranscriptCleaner.Clean(remoteLines).Lines); retries.Add([]); continue;
                }
                var argsWhisper = new List<string> { "-m", Path.Combine(Models, ModelStore.All[1].File), "-f", audio, "-l", settings.SpeechLanguage, "-ml", "1", "-mc", "-1", "-ojf", "-of", output, "-np", "-pp", "--suppress-nst" };
                if (PersonalDictionary.Prompt(settings.PersonalDictionary) is { } prompt) argsWhisper.AddRange(["--prompt", prompt, "--carry-initial-prompt"]);
                if (File.Exists(Path.Combine(Models, ModelStore.All[0].File))) argsWhisper.AddRange(["--vad", "-vm", Path.Combine(Models, ModelStore.All[0].File)]);
                var whisper = await ToolProcess.RunAsync(Tool("whisper-cli"), argsWhisper, "", scratch, TimeSpan.FromHours(6), cancel);
                if (whisper.Status != 0) throw new IOException("whisper-cli: " + whisper.ErrorTail);
                var lines = Transcripts.ParseWhisper(await File.ReadAllBytesAsync(output + ".json", cancel), split ? t => Diarizer.SpeakerAt(t, segments) : null);
                if (split) lines = lines.Select(l => l with { Voice = l.Voice ?? Diarizer.SpeakerAt(l.Start, segments, double.PositiveInfinity) }).ToArray();
                var cleaned = await Task.Run(() => TranscriptCleaner.Clean(lines, (from, to) =>
                {
                    cancel.ThrowIfCancellationRequested(); progress?.Report("Repairing transcript · " + label + " · " + Transcripts.Clock(from));
                    var slice = Path.Combine(scratch, name + "-" + ((int)from).ToString(CultureInfo.InvariantCulture) + "-" + ((int)to).ToString(CultureInfo.InvariantCulture));
                    using (var reader = new AudioFileReader(audio)) { var range = new OffsetSampleProvider(reader) { SkipOver = TimeSpan.FromSeconds(from), Take = TimeSpan.FromSeconds(to - from) }; WaveFileWriter.CreateWaveFile16(slice + ".wav", range); }
                    var args = argsWhisper.ToArray(); args[Array.IndexOf(args, "-f") + 1] = slice + ".wav"; args[Array.IndexOf(args, "-of") + 1] = slice; args[Array.IndexOf(args, "-mc") + 1] = "0";
                    var result = ToolProcess.RunAsync(Tool("whisper-cli"), args, "", scratch, TimeSpan.FromHours(3), cancel).GetAwaiter().GetResult();
                    if (result.Status != 0) throw new IOException("Second whisper pass failed: " + result.ErrorTail);
                    var again = Transcripts.ParseWhisper(File.ReadAllBytes(slice + ".json"), split ? t => Diarizer.SpeakerAt(t + from, segments) : null).Select(l => l with { Start = l.Start + from, End = l.End + from }).ToArray();
                    return split ? again.Select(l => l with { Voice = l.Voice ?? Diarizer.SpeakerAt(l.Start, segments, double.PositiveInfinity) }).ToArray() : again;
                }), cancel);
                perTrack.Add(cleaned.Lines); retries.Add(cleaned.Retried);
            }
            if (names.IndexOf("Me") is var me && me >= 0 && names.IndexOf("Others") is var others && others >= 0)
            {
                var leaks = await Task.Run(() => AudioAnalysis.Leak(Envelope(audioPaths[me]), Envelope(audioPaths[others])) >= AudioAnalysis.LeakThreshold, cancel);
                var mic = leaks ? TranscriptCleaner.DropLeak(perTrack[me], perTrack[others], retries[me]).Kept : perTrack[me]; perTrack[me] = TranscriptCleaner.Dedupe(mic, perTrack[others]).Kept;
            }
            var heard = perTrack.SelectMany((lines, track) => lines.Select(line => (Track: track, Line: line))).OrderBy(x => x.Line.Start).ToArray();
            var labels = Transcripts.Labels(heard.Select(h => (h.Track, h.Line.Voice)).ToArray(), names);
            folder=Current();if(!Directory.Exists(folder))throw new IOException("The meeting was removed while transcribing");
            var currentMeta=Workspace.ReadMeta(folder)??meta;
            var rendered = Transcripts.Render(heard.Select((h, i) => new NamedLine(h.Line.Start, labels[i], h.Line.Text)).ToArray(), currentMeta.Title, meta.StartedAt, duration);
            JsonFiles.AtomicWrite(Path.Combine(folder, "transcript.md"), rendered); var current = Workspace.ReadMeta(folder) ?? meta; current.TranscriptError = null; Workspace.WriteMeta(folder, current);
            if (File.Exists(Path.Combine(folder, "comments.json"))) CommentFiles.Save(folder, CommentFiles.Read(folder), current.Title);
            if (settings.CompressAudio) await AudioCompression.CompressAsync(folder, cancel);
        }
        catch (Exception e) when (e is not OperationCanceledException) { folder=Current();if(!Directory.Exists(folder))throw;var current = Workspace.ReadMeta(folder) ?? meta; current.TranscriptError = e.Message; Workspace.WriteMeta(folder, current); throw; }
        finally { Directory.Delete(scratch, true); }
    }
    private static IReadOnlyList<double> Envelope(string file)
    {
        using var reader = new AudioFileReader(file); var window = reader.WaveFormat.SampleRate / 10; var buffer = new float[window]; var result = new List<double>();
        while (reader.Read(buffer, 0, window) == window) { double squares = 0; foreach (var sample in buffer) squares += (double)sample * sample; result.Add(Math.Log(Math.Sqrt(squares / window) + 1e-6)); }
        return result;
    }

}
