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
        // A settings file kept elsewhere through a link stays a link: its target is written.
        let file = target.file.resolvingSymlinksInPath()
        let existing: Data?
        if FileManager.default.fileExists(atPath: file.path) {
            existing = try Data(contentsOf: file)
        } else {
            existing = nil
        }
        guard let merged = try HookConfigMerger.merged(existing, hooks: target.hooks, command: command) else {
            return false
        }
        if let existing {
            let backup = target.file.path + Self.backupSuffix
            if !FileManager.default.fileExists(atPath: backup) {
                // It may hold tokens: only the owner may read it.
                guard FileManager.default.createFile(
                    atPath: backup, contents: existing, attributes: [.posixPermissions: 0o600])
                else { throw CocoaError(.fileWriteUnknown) }
            }
        }
        let permissions = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions]
        try merged.write(to: file, options: .atomic)
        // The atomic rename gives the file default permissions; keep the owner's.
        if let permissions {
            try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path)
        }
        return true
    }
}
