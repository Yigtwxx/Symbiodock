import Foundation

/// Length-prefixed framing for the bridge socket: 4-byte big-endian length + body.
public enum AnswerFrame {
    public static let maxLength = 1 << 20

    public enum FrameError: Error, Equatable {
        case tooLarge(Int)
    }

    public static func encode(_ body: Data) -> Data {
        var length = UInt32(truncatingIfNeeded: body.count).bigEndian
        var framed = Data(bytes: &length, count: 4)
        framed.append(body)
        return framed
    }

    /// Returns the first body and the bytes consumed, or nil if incomplete.
    /// Throws if the declared length exceeds `maxLength`.
    public static func decode(_ buffer: Data) throws -> (body: Data, consumed: Int)? {
        guard buffer.count >= 4 else { return nil }
        let start = buffer.startIndex
        let length = buffer[start..<start + 4].reduce(0) { ($0 << 8) | Int($1) }
        guard length <= maxLength else { throw FrameError.tooLarge(length) }
        guard buffer.count >= 4 + length else { return nil }
        return (Data(buffer[start + 4..<start + 4 + length]), 4 + length)
    }
}

/// What `symbiodock-bridge` sends the app: the hook payload exactly as the tool wrote it.
public struct BridgeEnvelope: Codable, Sendable {
    public let source: HookSource
    public let payload: Data

    public init(source: HookSource, payload: Data) {
        self.source = source
        self.payload = payload
    }
}
