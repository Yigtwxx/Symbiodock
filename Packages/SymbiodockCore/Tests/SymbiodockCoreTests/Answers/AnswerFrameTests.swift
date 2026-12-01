import Foundation
import Testing
@testable import SymbiodockCore

struct AnswerFrameTests {
    private func decode(_ data: Data) throws -> (body: Data, consumed: Int) {
        let result = try AnswerFrame.decode(data)
        return try #require(result)
    }

    @Test func roundTrips() throws {
        let body = Data("hello".utf8)
        let framed = AnswerFrame.encode(body)
        #expect(framed.count == body.count + 4)
        let decoded = try decode(framed)
        #expect(decoded.body == body)
        #expect(decoded.consumed == framed.count)
    }

    @Test func splitBufferReturnsNilUntilComplete() throws {
        let framed = AnswerFrame.encode(Data("abcdef".utf8))
        #expect(try AnswerFrame.decode(framed.prefix(2)) == nil)
        #expect(try AnswerFrame.decode(framed.prefix(framed.count - 1)) == nil)
        #expect(try AnswerFrame.decode(framed) != nil)
    }

    @Test func consumesOnlyFirstFrame() throws {
        let first = AnswerFrame.encode(Data("one".utf8))
        let buffer = first + AnswerFrame.encode(Data("two".utf8))
        let decoded = try decode(buffer)
        #expect(decoded.body == Data("one".utf8))
        #expect(decoded.consumed == first.count)
    }

    @Test func worksOnSlicedData() throws {
        let framed = Data([9, 9]) + AnswerFrame.encode(Data("x".utf8))
        let decoded = try decode(framed.dropFirst(2))
        #expect(decoded.body == Data("x".utf8))
    }

    @Test func oversizeThrows() {
        let header = Data([0x00, 0x10, 0x00, 0x01])
        #expect(throws: AnswerFrame.FrameError.self) { try AnswerFrame.decode(header) }
    }

    @Test func emptyBodyRoundTrips() throws {
        let decoded = try decode(AnswerFrame.encode(Data()))
        #expect(decoded.body.isEmpty)
        #expect(decoded.consumed == 4)
    }

    @Test func envelopeRoundTrips() throws {
        let envelope = BridgeEnvelope(source: .codex, payload: Data("{}".utf8))
        let data = try JSONEncoder().encode(envelope)
        let back = try JSONDecoder().decode(BridgeEnvelope.self, from: data)
        #expect(back.source == .codex)
        #expect(back.payload == Data("{}".utf8))
    }
}
