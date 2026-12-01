import Foundation

/// A JSON value that keeps what a settings file's owner wrote: object members in their
/// order and numbers as their literal text (`1.0`, `1e3` and `-0` stay as written).
///
/// It reads strict RFC 8259 JSON: no comments, no trailing commas and no duplicate keys,
/// so an ambiguous file is never rewritten. It writes the layout of JavaScript's
/// `JSON.stringify(value, null, 2)` (Claude Code's `settings.json`), or a layout read
/// from the file itself, so that a rewrite changes no line it does not have to.
public enum OrderedJSON: Equatable, Sendable {
    public struct Member: Equatable, Sendable {
        public var key: String
        public var value: OrderedJSON

        public init(_ key: String, _ value: OrderedJSON) {
            self.key = key
            self.value = value
        }
    }

    case object([Member])
    case array([OrderedJSON])
    case string(String)
    /// The number's literal text, exactly as written.
    case number(String)
    case bool(Bool)
    case null

    /// No offsets or text: errors must not carry a settings file's contents.
    public enum ParseError: Error, Equatable {
        case invalid
        case duplicateKey
        case tooDeep
    }

    /// How a pretty-printed file is laid out.
    public struct Layout: Equatable, Sendable {
        /// Spaces per nesting level.
        public var indent: Int
        /// `"key" : value` instead of `"key": value`.
        public var spaceBeforeColon: Bool
        /// `/` written as `\/`.
        public var escapesSlash: Bool
        /// Empty containers written as `[`, a blank line and `]` instead of `[]`.
        public var emptyOnTwoLines: Bool

        public init(indent: Int, spaceBeforeColon: Bool, escapesSlash: Bool, emptyOnTwoLines: Bool) {
            self.indent = indent
            self.spaceBeforeColon = spaceBeforeColon
            self.escapesSlash = escapesSlash
            self.emptyOnTwoLines = emptyOnTwoLines
        }

        /// `JSON.stringify(value, null, 2)`.
        public static let javaScript = Layout(
            indent: 2, spaceBeforeColon: false, escapesSlash: false, emptyOnTwoLines: false)
        /// Foundation's `JSONSerialization` with `.prettyPrinted`.
        public static let foundation = Layout(
            indent: 2, spaceBeforeColon: true, escapesSlash: true, emptyOnTwoLines: true)
    }

    /// The members of an object, or nil.
    public var members: [Member]? {
        if case .object(let members) = self { return members }
        return nil
    }

    /// The value of an object's member, or nil.
    public subscript(key: String) -> OrderedJSON? {
        members?.first { $0.key == key }?.value
    }

    public static func parse(_ data: Data) throws -> OrderedJSON {
        try parseWithLayout(data).value
    }

    /// Parses the whole input and reports the layout it was written in. A layout that cannot
    /// be told (a one-line file) is reported as `.javaScript`.
    public static func parseWithLayout(_ data: Data) throws -> (value: OrderedJSON, layout: Layout) {
        var parser = Parser(bytes: [UInt8](data))
        parser.skipWhitespace()
        let value = try parser.value(depth: 0)
        parser.skipWhitespace()
        guard parser.atEnd else { throw ParseError.invalid }
        var layout = Layout.javaScript
        if let indent = parser.firstIndent { layout.indent = indent }
        layout.spaceBeforeColon = parser.sawSpaceBeforeColon
        layout.escapesSlash = parser.sawEscapedSlash
        layout.emptyOnTwoLines = parser.sawEmptyOnTwoLines
        return (value, layout)
    }

    /// The pretty-printed text, without a trailing newline.
    public func serialized(_ layout: Layout = .javaScript) -> String {
        var out = ""
        write(into: &out, depth: 0, layout: layout)
        return out
    }

    private func write(into out: inout String, depth: Int, layout: Layout) {
        switch self {
        case .null: out += "null"
        case .bool(let value): out += value ? "true" : "false"
        case .number(let literal): out += literal
        case .string(let value): Self.writeString(value, into: &out, layout: layout)
        case .array(let items):
            Self.writeContainer(
                open: "[", close: "]", count: items.count, into: &out, depth: depth, layout: layout
            ) { index, out in
                items[index].write(into: &out, depth: depth + 1, layout: layout)
            }
        case .object(let members):
            Self.writeContainer(
                open: "{", close: "}", count: members.count, into: &out, depth: depth, layout: layout
            ) { index, out in
                Self.writeString(members[index].key, into: &out, layout: layout)
                out += layout.spaceBeforeColon ? " : " : ": "
                members[index].value.write(into: &out, depth: depth + 1, layout: layout)
            }
        }
    }

    private static func writeContainer(
        open: String, close: String, count: Int, into out: inout String, depth: Int, layout: Layout,
        element: (Int, inout String) -> Void
    ) {
        let inner = String(repeating: " ", count: layout.indent * (depth + 1))
        let outer = String(repeating: " ", count: layout.indent * depth)
        guard count > 0 else {
            out += layout.emptyOnTwoLines ? open + "\n\n" + outer + close : open + close
            return
        }
        out += open + "\n"
        for index in 0..<count {
            out += inner
            element(index, &out)
            out += index == count - 1 ? "\n" : ",\n"
        }
        out += outer + close
    }

    private static func writeString(_ value: String, into out: inout String, layout: Layout) {
        out += "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "/" where layout.escapesSlash: out += "\\/"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where scalar.value < 0x20:
                let hex = String(scalar.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
    }
}

private struct Parser {
    let bytes: [UInt8]
    var index = 0
    var firstIndent: Int?
    var sawSpaceBeforeColon = false
    var sawEscapedSlash = false
    var sawEmptyOnTwoLines = false
    private var sawFirstColon = false

    /// Deep enough for any settings file, shallow enough for the stack.
    static let maxDepth = 256

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    var atEnd: Bool { index == bytes.count }

    private var current: UInt8? { index < bytes.count ? bytes[index] : nil }

    /// Skips whitespace and returns what it skipped.
    @discardableResult
    mutating func skipWhitespace() -> ArraySlice<UInt8> {
        let start = index
        while let byte = current, byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 {
            index += 1
        }
        return bytes[start..<index]
    }

    private mutating func expect(_ byte: UInt8) throws {
        guard current == byte else { throw OrderedJSON.ParseError.invalid }
        index += 1
    }

    mutating func value(depth: Int) throws -> OrderedJSON {
        guard depth < Self.maxDepth else { throw OrderedJSON.ParseError.tooDeep }
        guard let byte = current else { throw OrderedJSON.ParseError.invalid }
        switch byte {
        case UInt8(ascii: "{"): return try object(depth: depth)
        case UInt8(ascii: "["): return try array(depth: depth)
        case UInt8(ascii: "\""): return .string(try string())
        case UInt8(ascii: "t"): try literal("true"); return .bool(true)
        case UInt8(ascii: "f"): try literal("false"); return .bool(false)
        case UInt8(ascii: "n"): try literal("null"); return .null
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return .number(try number())
        default: throw OrderedJSON.ParseError.invalid
        }
    }

    private mutating func literal(_ word: String) throws {
        for byte in word.utf8 { try expect(byte) }
    }

    /// Records the indent of the first container's first element.
    private mutating func noteIndent(_ space: ArraySlice<UInt8>) {
        guard firstIndent == nil, let newline = space.lastIndex(of: 0x0A) else { return }
        let lead = space[(newline + 1)...]
        if !lead.isEmpty, lead.count <= 8, lead.allSatisfy({ $0 == 0x20 }) { firstIndent = lead.count }
    }

    private mutating func object(depth: Int) throws -> OrderedJSON {
        try expect(UInt8(ascii: "{"))
        let space = skipWhitespace()
        if current == UInt8(ascii: "}") {
            index += 1
            if space.contains(0x0A) { sawEmptyOnTwoLines = true }
            return .object([])
        }
        noteIndent(space)
        var members: [OrderedJSON.Member] = []
        var keys = Set<String>()
        while true {
            guard current == UInt8(ascii: "\"") else { throw OrderedJSON.ParseError.invalid }
            let key = try string()
            guard keys.insert(key).inserted else { throw OrderedJSON.ParseError.duplicateKey }
            let beforeColon = skipWhitespace()
            if !sawFirstColon {
                sawFirstColon = true
                sawSpaceBeforeColon = !beforeColon.isEmpty
            }
            try expect(UInt8(ascii: ":"))
            skipWhitespace()
            members.append(.init(key, try value(depth: depth + 1)))
            skipWhitespace()
            if current == UInt8(ascii: ",") {
                index += 1
                skipWhitespace()
                continue
            }
            try expect(UInt8(ascii: "}"))
            return .object(members)
        }
    }

    private mutating func array(depth: Int) throws -> OrderedJSON {
        try expect(UInt8(ascii: "["))
        let space = skipWhitespace()
        if current == UInt8(ascii: "]") {
            index += 1
            if space.contains(0x0A) { sawEmptyOnTwoLines = true }
            return .array([])
        }
        noteIndent(space)
        var items: [OrderedJSON] = []
        while true {
            items.append(try value(depth: depth + 1))
            skipWhitespace()
            if current == UInt8(ascii: ",") {
                index += 1
                skipWhitespace()
                continue
            }
            try expect(UInt8(ascii: "]"))
            return .array(items)
        }
    }

    private mutating func number() throws -> String {
        let start = index
        if current == UInt8(ascii: "-") { index += 1 }
        if current == UInt8(ascii: "0") {
            index += 1
        } else {
            try digits()
        }
        if current == UInt8(ascii: ".") {
            index += 1
            try digits()
        }
        if current == UInt8(ascii: "e") || current == UInt8(ascii: "E") {
            index += 1
            if current == UInt8(ascii: "+") || current == UInt8(ascii: "-") { index += 1 }
            try digits()
        }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    /// One or more digits.
    private mutating func digits() throws {
        let start = index
        while let byte = current, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) { index += 1 }
        guard index > start else { throw OrderedJSON.ParseError.invalid }
    }

    private mutating func string() throws -> String {
        try expect(UInt8(ascii: "\""))
        var out: [UInt8] = []
        while true {
            guard let byte = current else { throw OrderedJSON.ParseError.invalid }
            index += 1
            switch byte {
            case UInt8(ascii: "\""):
                // Invalid UTF-8 does not survive a decode and re-encode unchanged.
                let text = String(decoding: out, as: UTF8.self)
                guard Array(text.utf8) == out else { throw OrderedJSON.ParseError.invalid }
                return text
            case UInt8(ascii: "\\"):
                try escape(into: &out)
            case 0..<0x20:
                throw OrderedJSON.ParseError.invalid
            default:
                out.append(byte)
            }
        }
    }

    private mutating func escape(into out: inout [UInt8]) throws {
        guard let byte = current else { throw OrderedJSON.ParseError.invalid }
        index += 1
        switch byte {
        case UInt8(ascii: "\""): out.append(byte)
        case UInt8(ascii: "\\"): out.append(byte)
        case UInt8(ascii: "/"):
            sawEscapedSlash = true
            out.append(byte)
        case UInt8(ascii: "b"): out.append(0x08)
        case UInt8(ascii: "f"): out.append(0x0C)
        case UInt8(ascii: "n"): out.append(0x0A)
        case UInt8(ascii: "r"): out.append(0x0D)
        case UInt8(ascii: "t"): out.append(0x09)
        case UInt8(ascii: "u"):
            var code = try hex4()
            if (0xD800...0xDBFF).contains(code) {
                // A high surrogate must be followed by an escaped low one.
                try expect(UInt8(ascii: "\\"))
                try expect(UInt8(ascii: "u"))
                let low = try hex4()
                guard (0xDC00...0xDFFF).contains(low) else { throw OrderedJSON.ParseError.invalid }
                code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
            } else if (0xDC00...0xDFFF).contains(code) {
                throw OrderedJSON.ParseError.invalid
            }
            guard let scalar = Unicode.Scalar(code) else { throw OrderedJSON.ParseError.invalid }
            out.append(contentsOf: Array(String(Character(scalar)).utf8))
        default:
            throw OrderedJSON.ParseError.invalid
        }
    }

    private mutating func hex4() throws -> UInt32 {
        var code: UInt32 = 0
        for _ in 0..<4 {
            guard let byte = current else { throw OrderedJSON.ParseError.invalid }
            let digit: UInt32
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = UInt32(byte - UInt8(ascii: "0"))
            case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = UInt32(byte - UInt8(ascii: "a") + 10)
            case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = UInt32(byte - UInt8(ascii: "A") + 10)
            default: throw OrderedJSON.ParseError.invalid
            }
            code = code << 4 | digit
            index += 1
        }
        return code
    }
}
