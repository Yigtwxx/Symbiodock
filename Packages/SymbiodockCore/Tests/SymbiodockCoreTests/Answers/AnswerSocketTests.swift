import Foundation
import Testing

@testable import SymbiodockCore

struct AnswerSocketTests {
    private let env = [AnswerSocket.environmentKey: "/tmp/x.sock"]

    @Test func defaultPathIsInApplicationSupport() {
        #expect(AnswerSocket.path.hasSuffix("/Library/Application Support/Symbiodock/answer.sock"))
        #expect(AnswerSocket.path(environment: [:], allowOverride: true) == AnswerSocket.path)
    }

    @Test func overrideHonouredOnlyWhenAllowed() {
        #expect(AnswerSocket.path(environment: env, allowOverride: true) == "/tmp/x.sock")
        #expect(AnswerSocket.path(environment: env, allowOverride: false) == AnswerSocket.path)
    }

    @Test func emptyOverrideIsIgnored() {
        let empty = [AnswerSocket.environmentKey: ""]
        #expect(AnswerSocket.path(environment: empty, allowOverride: true) == AnswerSocket.path)
    }

    @Test func socketAddressLimit() {
        #expect(AnswerSocket.fitsSocketAddress(String(repeating: "a", count: 103)))
        #expect(!AnswerSocket.fitsSocketAddress(String(repeating: "a", count: 104)))
    }
}
