import Darwin
import Foundation
import SymbiodockCore
import os

/// Adds the `symbiodock-bridge` command hooks to Claude Code's and Codex's user settings,
/// on every launch, off the main thread (spec §4.2). Other entries are never changed.
struct HookInstaller: Sendable {
    /// Counts and outcomes only; never a path or a file's contents.
    private static let log = Logger(subsystem: "com.yigtwxx.Symbiodock", category: "answers")
    static let backupSuffix = ".symbiodock-backup"

    struct Outcome: Sendable {
        /// A settings file could not be read, parsed or written; it was left as it was.
        var unreadable = false
        /// Codex's hooks file was written now: Codex asks for approval in `/hooks`.
        var codexChanged = false
    }

    private struct Target {
        let source: HookSource
        /// The tool's folder; nothing is installed when it does not exist.
        let folder: URL
        let file: URL
        let hooks: [HookConfigMerger.Hook]
    }

    let bridge: URL
    let home: URL

    init(
        bridge: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/symbiodock-bridge"),
        home: URL = URL(fileURLWithPath: NSHomeDirectory())
    ) {
        self.bridge = bridge
        self.home = home
    }

    #if DEBUG
    static var isSkipped: Bool { ProcessInfo.processInfo.environment["SYMBIODOCK_SKIP_HOOKS"] == "1" }
    #else
    static let isSkipped = false
    #endif

    /// Blocking file work; call off the main thread.
    func installAll() -> Outcome {
        var outcome = Outcome()
        let path = bridge.path
        // Inside the command's double quotes these would be read by the shell.
        guard FileManager.default.isExecutableFile(atPath: path),
              !path.contains(where: { "\"$`\\".contains($0) })
        else {
            Self.log.error("hooks: bridge missing or its path cannot be quoted")
            return outcome
        }
        let claude = home.appendingPathComponent(".claude", isDirectory: true)
        let codex = home.appendingPathComponent(".codex", isDirectory: true)
        let targets = [
            Target(
                source: .claude, folder: claude, file: claude.appendingPathComponent("settings.json"),
                hooks: HookConfigMerger.claudeHooks),
            Target(
                source: .codex, folder: codex, file: codex.appendingPathComponent("hooks.json"),
                hooks: HookConfigMerger.codexHooks),
        ]
        var written = 0
        for target in targets {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: target.folder.path, isDirectory: &isFolder),
                  isFolder.boolValue
            else { continue }
            let command = "\"\(path)\" --source \(target.source.rawValue)"
            do {
                if try install(target, command: command) {
                    written += 1
                    if target.source == .codex { outcome.codexChanged = true }
                }
            } catch {
                outcome.unreadable = true
                Self.log.error("hooks: \(target.source.rawValue, privacy: .public) settings left untouched")
            }
        }
        Self.log.notice("hooks: \(written, privacy: .public) file(s) updated")
        return outcome
    }

    /// Returns whether the file was written.
    private func install(_ target: Target, command: String) throws -> Bool {
        // A settings file kept elsewhere through a link stays a link: its target is written,
        // and the backup sits beside the target, so every link to it shares one backup.
        let path = try Self.resolvedPath(target.file.path)
        var info = stat()
        let exists = stat(path, &info) == 0
        let existing = exists ? try Data(contentsOf: URL(fileURLWithPath: path)) : nil
        guard let merged = try HookConfigMerger.merged(existing, hooks: target.hooks, command: command) else {
            return false
        }
        // It may hold tokens: a new file is the owner's alone; an old one keeps its mode.
        let mode = exists ? info.st_mode & 0o7777 : 0o600
        if let existing {
            let backup = path + Self.backupSuffix
            if !FileManager.default.fileExists(atPath: backup) {
                try Self.writeNew(existing, at: backup, mode: mode)
            }
        }
        try Self.replace(path, with: merged, mode: mode)
        return true
    }

    /// The path with every link resolved; a dangling link throws, so it is never replaced.
    private static func resolvedPath(_ path: String) throws -> String {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var info = stat()
        if lstat(resolved, &info) == 0, (info.st_mode & S_IFMT) == S_IFLNK {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return resolved
    }

    /// Writes a file that must not exist yet, created with `mode` from the start.
    private static func writeNew(_ data: Data, at path: String, mode: mode_t) throws {
        let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        var ok = fchmod(fd, mode) == 0 && writeAll(fd, data) && fsync(fd) == 0
        ok = close(fd) == 0 && ok
        guard ok else {
            unlink(path)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    /// Replaces the file atomically. The new contents are never readable with other
    /// permissions than `mode`, not even for a moment.
    private static func replace(_ path: String, with data: Data, mode: mode_t) throws {
        let folder = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        let temporary = (folder as NSString).appendingPathComponent(".\(name).symbiodock-\(UUID().uuidString)")
        try writeNew(data, at: temporary, mode: mode)
        guard rename(temporary, path) == 0 else {
            unlink(temporary)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let written = write(fd, base + offset, raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += written
            }
            return true
        }
    }
}
