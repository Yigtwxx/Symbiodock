import Darwin
import Foundation
import SymbiodockCore

// Hook command: forwards the hook's stdin to the Symbiodock app and prints the reply.
// Every failure exits 0 with no output so the agent falls back to its terminal prompt.

func bail() -> Never { exit(0) }

func parseSource() -> HookSource? {
    let args = CommandLine.arguments
    guard let index = args.firstIndex(of: "--source"), index + 1 < args.count else { return nil }
    return HookSource(rawValue: args[index + 1])
}

func readStdin(limit: Int) -> Data? {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    while data.count <= limit {
        let count = read(STDIN_FILENO, &buffer, buffer.count)
        if count < 0 {
            if errno == EINTR { continue }
            return nil
        }
        if count == 0 { break }
        data.append(buffer, count: count)
    }
    return data.count > limit ? nil : data
}

func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    var offset = 0
    return data.withUnsafeBytes { raw -> Bool in
        while offset < raw.count {
            let written = write(fd, raw.baseAddress! + offset, raw.count - offset)
            if written < 0 {
                if errno == EINTR { continue }
                return false
            }
            offset += written
        }
        return true
    }
}

func connectSocket(path: String) -> Int32? {
    guard AnswerSocket.fitsSocketAddress(path) else { return nil }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        for (index, byte) in bytes.enumerated() { raw[index] = byte }
        raw[bytes.count] = 0
    }
    let size = socklen_t(MemoryLayout<sockaddr_un>.size)
    let result = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, size) }
    }
    guard result == 0 else {
        close(fd)
        return nil
    }
    return fd
}

signal(SIGPIPE, SIG_IGN)

guard let source = parseSource() else { bail() }
guard let payload = readStdin(limit: AnswerFrame.maxLength) else { bail() }

#if DEBUG
let allowOverride = true
#else
let allowOverride = false
#endif
let path = AnswerSocket.path(environment: ProcessInfo.processInfo.environment, allowOverride: allowOverride)

guard let fd = connectSocket(path: path) else { bail() }
guard let request = try? JSONEncoder().encode(BridgeEnvelope(source: source, payload: payload)),
    writeAll(fd, AnswerFrame.encode(request))
else { bail() }

/// Codex kills the hook after `HookConfigMerger.codexHookTimeout`; the bridge leaves first so
/// the terminal approval appears. Claude's hook runs beside its terminal dialog: no deadline.
func deadlineSeconds() -> Double? {
    guard source == .codex else { return nil }
    #if DEBUG
    if let text = ProcessInfo.processInfo.environment["SYMBIODOCK_BRIDGE_DEADLINE"],
        let seconds = Double(text), seconds > 0
    {
        return seconds
    }
    #endif
    return Double(HookConfigMerger.codexBridgeDeadline)
}

let deadline = deadlineSeconds().map { Date().addingTimeInterval($0) }

var received = Data()
var chunk = [UInt8](repeating: 0, count: 65536)
while true {
    do {
        if let frame = try AnswerFrame.decode(received) {
            if !frame.body.isEmpty { _ = writeAll(STDOUT_FILENO, frame.body) }
            exit(0)
        }
    } catch {
        bail()
    }
    if let deadline {
        let left = Int32(min(deadline.timeIntervalSinceNow * 1000, Double(Int32.max)))
        if left <= 0 { close(fd); bail() }
        var wait = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ready = poll(&wait, 1, left)
        if ready < 0 {
            if errno == EINTR { continue }
            bail()
        }
        // Timed out: no answer, so the terminal asks; closing tells the app to drop the card.
        if ready == 0 { close(fd); bail() }
    }
    let count = read(fd, &chunk, chunk.count)
    if count < 0 {
        if errno == EINTR { continue }
        bail()
    }
    if count == 0 { bail() }
    received.append(chunk, count: count)
}
