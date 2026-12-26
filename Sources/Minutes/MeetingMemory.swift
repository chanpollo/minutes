import Darwin
import Foundation

enum MeetingMemory {
    static var path: String { UserDefaults.standard.string(forKey: "memoryFolder") ?? "" }
    static var exportPath: String {
        UserDefaults.standard.bool(forKey: "memoryExport") ? path : ""
    }

    // Each meeting owns just one generated file. Leave personal notes alone.
    static func save(_ summary: URL, id: String, destination: String) throws {
        guard !destination.isEmpty, let uuid = UUID(uuidString: id), summary.lastPathComponent == "summary.md",
              let meta = Workspace.readMeta(summary.deletingLastPathComponent()), meta.id == id,
              meta.endedAt != nil, meta.confidential != true, meta.sentAnyway != true else { return }
        let root = try directory(destination)
        let file = root.appendingPathComponent("Minutes-\(uuid.uuidString).md")
        let marker = "<!-- Minutes \(uuid.uuidString) -->\n"
        if FileManager.default.fileExists(atPath: file.path) {
            guard try read(file).hasPrefix(marker) else { throw CocoaError(.fileWriteFileExists) }
        }
        let text = try read(summary)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        try (marker + text).write(to: file, atomically: true, encoding: .utf8)
    }

    struct Source: Hashable {
        let file: URL
        let label: String
        let original: URL?
        let meetingID: String?

        var available: Bool {
            guard let original, let meetingID else { return true }
            guard let meta = Workspace.readMeta(original), meta.id == meetingID else { return false }
            return meta.endedAt != nil && meta.confidential != true && meta.sentAnyway != true
                && FileManager.default.fileExists(atPath: file.path)
        }

        func load() throws -> String {
            guard available else { throw CocoaError(.fileReadNoPermission) }
            _ = try directory(file.deletingLastPathComponent().path)
            var content = try read(file)
            if let meetingID, let uuid = UUID(uuidString: meetingID) {
                let marker = "<!-- Minutes \(uuid.uuidString) -->\n"
                guard content.hasPrefix(marker) else { throw CocoaError(.fileReadCorruptFile) }
                content.removeFirst(marker.count)
            } else if content.hasPrefix("<!-- Minutes ") {
                throw CocoaError(.fileReadNoPermission)
            }
            content = content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            return String(content.prefix(2000))
        }
    }

    // List names only. Never read the entire vault, or infer consent from an export alone.
    static func sources(_ path: String, excluding current: String,
                        meetings: () -> [(folder: URL, meta: MeetingMeta)] = Workspace.meetings) throws -> [Source] {
        guard !path.isEmpty else { return [] }
        let root = try directory(path)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        guard !names.contains("meta.json") else { throw CocoaError(.fileReadNoPermission) }
        var notes = [Source]()
        var exports = Set<String>()
        for name in names where !name.hasPrefix(".") && name.lowercased().hasSuffix(".md") {
            if name.lowercased().hasPrefix("minutes-"), UUID(uuidString: String(name.dropFirst(8).dropLast(3))) != nil {
                exports.insert(name)
                continue
            }
            let file = root.appendingPathComponent(name)
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true else { continue }
            notes.append(Source(file: file, label: name, original: nil, meetingID: nil))
        }
        notes.sort { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
        guard !exports.isEmpty else { return notes }
        var recent = [Source]()
        for (folder, meta) in meetings() {
            guard meta.id != current, let key = UUID(uuidString: meta.id)?.uuidString,
                  meta.endedAt != nil, meta.confidential != true, meta.sentAnyway != true else { continue }
            let name = "Minutes-\(key).md"
            guard exports.remove(name) != nil else { continue }
            let label = Workspace.folderName(title: meta.title, startedAt: meta.startedAt)
            recent.append(Source(file: root.appendingPathComponent(name), label: label, original: folder, meetingID: meta.id))
        }
        return recent + notes
    }

    // Local models sometimes repeat the suggested answer as though it was said aloud.
    static func groundedNotes(_ notes: String, memory: String, speech: String, previous: String) -> String {
        guard !memory.isEmpty else { return notes }
        func numbers(_ text: String) -> Set<Substring> { Set(text.split { !$0.isNumber }) }
        let external = numbers(memory).subtracting(numbers(speech)).subtracting(numbers(previous))
        guard !external.isDisjoint(with: numbers(notes)) else { return notes }
        return previous.isEmpty ? String(speech.suffix(300)) : previous
    }

    private static func directory(_ path: String) throws -> URL {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let attributes = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard path.hasPrefix("/"), attributes.isDirectory == true, attributes.isSymbolicLink != true else { throw CocoaError(.fileReadInvalidFileName) }
        return url
    }

    private static func read(_ file: URL) throws -> String {
        // A selected file can be replaced after listing. Check the open handle, not cached URL metadata.
        let root = open(file.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw CocoaError(.fileReadNoPermission) }
        defer { close(root) }
        let fd = openat(root, file.lastPathComponent, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        let limit = 1_048_576
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size <= limit, let data = try handle.read(upToCount: limit + 1),
              data.count <= limit, let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return text
    }
}
