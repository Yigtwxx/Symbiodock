import Foundation

/// Where the app listens for `symbiodock-bridge` connections.
public enum AnswerSocket {
    /// `sockaddr_un.sun_path` holds 104 bytes on macOS, including the trailing NUL.
    public static let maxPathBytes = 103

    public static let environmentKey = "SYMBIODOCK_ANSWER_SOCKET"

    /// The production path, `~/Library/Application Support/Symbiodock/answer.sock`.
    public static var path: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Symbiodock/answer.sock").path
    }

    /// The environment override is honoured only when `allowOverride` is true (Debug builds).
    public static func path(environment: [String: String], allowOverride: Bool) -> String {
        if allowOverride, let override = environment[environmentKey], !override.isEmpty {
            return override
        }
        return path
    }

    /// True when `path` fits into `sockaddr_un.sun_path`.
    public static func fitsSocketAddress(_ path: String) -> Bool {
        path.utf8.count <= maxPathBytes
    }
}
