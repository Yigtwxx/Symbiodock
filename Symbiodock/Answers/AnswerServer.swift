import Darwin
import Foundation
import SymbiodockCore
import os

/// Listens on the answer socket for `symbiodock-bridge` connections. One connection is one
/// pending question; it goes to `PendingQuestions`, which answers or releases it.
///
/// The listener runs on one serial queue and each connection on its own, so one slow or
/// silent bridge never holds up another; each queue's state is confined to it.
final class AnswerServer: @unchecked Sendable {
    /// Errors as numbers only; never a path or a payload.
    private static let log = Logger(subsystem: "com.yigtwxx.Symbiodock", category: "answers")

    private let path: String
    private let pending: PendingQuestions
    private let queue = DispatchQueue(label: "com.yigtwxx.Symbiodock.answers")
    /// Queue only.
    private var listenSource: DispatchSourceRead?
    /// Queue only. The listen source is suspended while the process is out of descriptors.
    private var acceptPaused = false

    init(path: String, pending: PendingQuestions) {
        self.path = path
        self.pending = pending
    }

    func start() {
        queue.async { self.listen() }
    }

    /// Stops accepting and removes the socket file. Pending connections are released by
    /// `PendingQuestions.releaseAll()`; the rest close with the process.
    func stop() {
        queue.sync {
            guard let source = listenSource else { return }
            // A suspended source never runs its cancel handler.
            if acceptPaused {
                acceptPaused = false
                source.resume()
            }
            source.cancel()
            listenSource = nil
            unlink(path)
        }
    }

    private func listen() {
        guard listenSource == nil else { return }
        guard AnswerSocket.fitsSocketAddress(path) else {
            Self.log.error("answer socket path too long")
            return
        }
        let folder = (path as NSString).deletingLastPathComponent
        if !FileManager.default.fileExists(atPath: folder) {
            do {
                try FileManager.default.createDirectory(
                    atPath: folder, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            } catch {
                Self.log.error("answer socket folder not created")
                return
            }
        }
        // A socket left by an earlier run; anything else at that path is not ours to delete.
        var info = stat()
        if lstat(path, &info) == 0 {
            guard (info.st_mode & S_IFMT) == S_IFSOCK else {
                Self.log.error("answer socket path is taken")
                return
            }
            unlink(path)
        }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            Self.log.error("answer socket: errno \(errno, privacy: .public)")
            return
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (index, byte) in bytes.enumerated() { raw[index] = byte }
            raw[bytes.count] = 0
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) }
        }
        guard bound == 0 else {
            Self.log.error("answer socket bind: errno \(errno, privacy: .public)")
            close(fd)
            return
        }
        guard chmod(path, 0o600) == 0, Darwin.listen(fd, 16) == 0 else {
            Self.log.error("answer socket listen: errno \(errno, privacy: .public)")
            close(fd)
            unlink(path)
            return
        }
        // Accept never blocks the queue: a client that left before it was accepted is skipped.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptAll(fd) }
        source.setCancelHandler { close(fd) }
        listenSource = source
        source.resume()
        Self.log.notice("answer socket listening")
    }

    private func acceptAll(_ listener: Int32) {
        while true {
            let client = accept(listener, nil, nil)
            if client < 0 {
                let code = errno
                if code == EINTR || code == ECONNABORTED { continue }
                // The waiting client stays queued and the listener stays readable: without a
                // pause the source would fire again at once and spin.
                if code == EMFILE || code == ENFILE || code == ENOBUFS || code == ENOMEM {
                    pauseAccepting(errno: code)
                }
                return
            }
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            // Never blocking: reads are driven by a read source, writes wait in `poll`.
            _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) | O_NONBLOCK)
            var uid: uid_t = 0
            var gid: gid_t = 0
            guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else {
                close(client)
                continue
            }
            var on: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

            let pending = pending
            let connection = AnswerConnection(
                fd: client, queue: DispatchQueue(label: "com.yigtwxx.Symbiodock.answers.connection"))
            connection.start(
                onRequest: { request, connection in
                    // Probed here, not on the main queue: it reads files.
                    let allowsBypass = PlanBypassProbe.isAllowed(for: request)
                    // Main-queue order keeps an add ahead of the same connection's close.
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            pending.add(request, connection: connection, allowsBypass: allowsBypass)
                        }
                    }
                },
                onClose: { id in
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { pending.connectionClosed(id) }
                    }
                })
        }
    }

    /// Stops accepting for a second while the process has no descriptor to spare.
    private func pauseAccepting(errno code: Int32) {
        guard let source = listenSource, !acceptPaused else { return }
        acceptPaused = true
        source.suspend()
        Self.log.error("answer socket accept paused: errno \(code, privacy: .public)")
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.resumeAccepting() }
    }

    private func resumeAccepting() {
        guard acceptPaused, let source = listenSource else { return }
        acceptPaused = false
        source.resume()
    }
}

/// One bridge connection. It reads one framed request, then waits: for the island's reply,
/// for a release, or for the bridge to close. Its state is confined to its own queue.
final class AnswerConnection: @unchecked Sendable {
    private enum Phase { case reading, pending, finished }

    let id = UUID()
    private let fd: Int32
    private let queue: DispatchQueue
    /// Queue only. The source and the connection keep each other alive until it is cancelled.
    private var source: DispatchSourceRead?
    private var buffer = Data()
    private var phase = Phase.reading
    private var onRequest: (@Sendable (HookRequest, AnswerConnection) -> Void)?
    private var onClose: (@Sendable (UUID) -> Void)?

    init(fd: Int32, queue: DispatchQueue) {
        self.fd = fd
        self.queue = queue
    }

    func start(
        onRequest: @escaping @Sendable (HookRequest, AnswerConnection) -> Void,
        onClose: @escaping @Sendable (UUID) -> Void
    ) {
        queue.async {
            self.onRequest = onRequest
            self.onClose = onClose
            let fd = self.fd
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: self.queue)
            source.setEventHandler { self.readAvailable() }
            source.setCancelHandler { close(fd) }
            self.source = source
            source.resume()
        }
    }

    /// Writes the framed reply, if any, and closes. Without a reply the bridge prints
    /// nothing and the tool asks in the terminal.
    func finish(replying reply: Data?) {
        queue.async {
            guard self.phase != .finished else { return }
            if let reply { _ = self.writeAll(AnswerFrame.encode(reply)) }
            self.closeNow()
        }
    }

    private func readAvailable() {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let count = read(fd, &chunk, chunk.count)
        if count < 0, errno == EINTR || errno == EAGAIN { return }
        guard count > 0 else {
            // End of file or an error: the bridge is gone.
            let wasPending = phase == .pending
            closeNow()
            if wasPending { onClose?(id) }
            return
        }
        // After the request, the bridge has nothing more to say; anything else is ignored.
        guard phase == .reading else { return }
        buffer.append(chunk, count: count)
        let frame: (body: Data, consumed: Int)?
        do {
            frame = try AnswerFrame.decode(buffer)
        } catch {
            // Too large: no decision, the terminal asks.
            closeNow()
            return
        }
        guard let frame else { return }
        buffer = Data()
        guard let envelope = try? JSONDecoder().decode(BridgeEnvelope.self, from: frame.body),
              let request = HookRequest.parse(source: envelope.source, payload: envelope.payload)
        else {
            closeNow()
            return
        }
        phase = .pending
        onRequest?(request, self)
    }

    private func closeNow() {
        guard phase != .finished else { return }
        phase = .finished
        buffer = Data()
        onRequest = nil
        source?.cancel()
        source = nil
    }

    /// A bridge that stops reading gets this long; then the reply is dropped.
    private static let writeDeadline: TimeInterval = 2

    private func writeAll(_ data: Data) -> Bool {
        let deadline = Date().addingTimeInterval(Self.writeDeadline)
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let written = write(fd, base + offset, raw.count - offset)
                if written >= 0 {
                    offset += written
                    continue
                }
                let code = errno
                if code == EINTR { continue }
                guard code == EAGAIN else { return false }
                let left = Int32(deadline.timeIntervalSinceNow * 1000)
                guard left > 0 else { return false }
                var wait = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let ready = poll(&wait, 1, left)
                if ready < 0, errno == EINTR { continue }
                guard ready > 0 else { return false }
            }
            return true
        }
    }
}
