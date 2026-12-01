import Combine
import Foundation
import SymbiodockCore
import os

/// The hook questions waiting for an answer from the island, oldest first. Each one holds
/// the bridge's connection until it is answered, released or closed by the bridge.
@MainActor
final class PendingQuestions: ObservableObject {
    struct Item: Identifiable {
        let id: UUID
        let request: HookRequest
        let received: Date
    }

    /// Counts only; never a question, a path or a session id.
    private static let log = Logger(subsystem: "com.yigtwxx.Symbiodock", category: "answers")

    @Published private(set) var items: [Item] = []
    private var connections: [UUID: AnswerConnection] = [:]

    /// Sends the answer to the bridge, closes its connection and forgets the question. An
    /// answer the question cannot take is no decision: the tool asks in the terminal.
    func answer(_ id: UUID, with answer: HookAnswer) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let reply = HookResponse.json(for: answer, to: item.request)
        remove(id)?.finish(replying: reply)
    }

    /// Closes the bridge's connection without a reply, so the tool asks in the terminal.
    func release(_ id: UUID) {
        remove(id)?.finish(replying: nil)
    }

    /// The oldest question a session asked, by the tool's session id.
    func item(forSession sessionID: String) -> Item? {
        guard !sessionID.isEmpty else { return nil }
        return items.first { $0.request.sessionID == sessionID }
    }

    /// The oldest question a listed session asked.
    func item(for session: AgentSession) -> Item? {
        items.first {
            PendingRelease.matches(
                session, source: $0.request.source, sessionID: $0.request.sessionID, cwd: $0.request.cwd)
        }
    }

    /// Lets go of the questions whose sessions show they are no longer asking (spec §4.3).
    func reconcile(with sessions: [AgentSession], now: Date = Date()) {
        let pending = items.map {
            PendingRelease.Pending(
                id: $0.id, source: $0.request.source, sessionID: $0.request.sessionID,
                cwd: $0.request.cwd, received: $0.received)
        }
        for id in PendingRelease.toRelease(pending, sessions: sessions, now: now) {
            release(id)
        }
    }

    /// Closes every connection without a reply; used on quit.
    func releaseAll() {
        for item in items { release(item.id) }
    }

    // MARK: - From the server

    func add(_ request: HookRequest, connection: AnswerConnection) {
        let item = Item(id: connection.id, request: request, received: Date())
        items.append(item)
        connections[item.id] = connection
        logCount()
    }

    /// The bridge went away (the tool ended the hook, or the session quit).
    func connectionClosed(_ id: UUID) {
        _ = remove(id)
    }

    private func remove(_ id: UUID) -> AnswerConnection? {
        guard let connection = connections.removeValue(forKey: id) else { return nil }
        items.removeAll { $0.id == id }
        logCount()
        return connection
    }

    private func logCount() {
        Self.log.notice("pending: \(self.items.count, privacy: .public)")
    }
}
