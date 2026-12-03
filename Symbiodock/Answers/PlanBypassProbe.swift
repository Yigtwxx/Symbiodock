import Darwin
import Foundation
import SymbiodockCore

/// Reads the files that tell whether a Claude Code session allows bypass permissions (spec §4).
/// Read only: nothing is written, and no path or content is logged.
enum PlanBypassProbe {
    /// A settings file larger than this is not a settings file; it is skipped.
    private static let settingsLimit = 1 << 20

    nonisolated static func isAllowed(for request: HookRequest) -> Bool {
        guard request.source == .claude, case .planApproval = request.question else { return false }
        var paths = [NSHomeDirectory() + "/.claude/settings.json"]
        if !request.cwd.isEmpty {
            paths.append(request.cwd + "/.claude/settings.json")
            paths.append(request.cwd + "/.claude/settings.local.json")
        }
        let settings = paths.compactMap { read($0, tail: settingsLimit, whole: true) }
        return PlanBypass.isAllowed(transcriptTail: transcriptTail(of: request), settings: settings)
    }

    /// The last `PlanBypass.transcriptTailBytes` of the session transcript; nil when unknown.
    private nonisolated static func transcriptTail(of request: HookRequest) -> Data? {
        guard let root = try? JSONSerialization.jsonObject(with: request.payload) as? [String: Any],
            let path = root["transcript_path"] as? String, !path.isEmpty
        else { return nil }
        return read(path, tail: PlanBypass.transcriptTailBytes, whole: false)
    }

    /// At most `tail` bytes from the end of a regular file. Never blocks on a FIFO and never
    /// reads past the size seen at open, so a device or a growing file cannot stall the
    /// connection queue. With `whole`, a file longer than `tail` gives nil.
    private nonisolated static func read(_ path: String, tail: Int, whole: Bool) -> Data? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let size = Int(info.st_size)
        if whole, size > tail { return nil }
        let count = min(size, tail)
        guard count > 0 else { return Data() }
        var buffer = [UInt8](repeating: 0, count: count)
        var done = 0
        while done < count {
            let got = buffer.withUnsafeMutableBytes { raw in
                pread(fd, raw.baseAddress! + done, count - done, off_t(size - count + done))
            }
            if got < 0, errno == EINTR { continue }
            guard got > 0 else { break }
            done += got
        }
        return Data(buffer.prefix(done))
    }
}
