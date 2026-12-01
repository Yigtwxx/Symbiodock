import Foundation
import Testing
@testable import SymbiodockCore

struct OrderedJSONTests {
    private func parse(_ text: String) throws -> OrderedJSON {
        try OrderedJSON.parse(Data(text.utf8))
    }

    /// `JSON.stringify(value, null, 2)` output, produced with Node.
    static let javaScriptText = #"""
    {
      "zeta": "a/b",
      "alpha": {
        "y": [],
        "x": {}
      },
      "count": 3
    }
    """#

    @Test func keyOrderIsKept() throws {
        let value = try parse(#"{"zeta":"a/b","alpha":{"y":[],"x":{}},"count":3}"#)
        #expect(value.members?.map(\.key) == ["zeta", "alpha", "count"])
        #expect(value["alpha"]?.members?.map(\.key) == ["y", "x"])
        #expect(value.serialized() == Self.javaScriptText)
    }

    @Test func javaScriptLayoutRoundTripsExactly() throws {
        let (value, layout) = try OrderedJSON.parseWithLayout(Data(Self.javaScriptText.utf8))
        #expect(layout == .javaScript)
        #expect(value.serialized(layout) == Self.javaScriptText)
    }

    @Test func numbersKeepTheirLiteralText() throws {
        let literals = ["1.0", "1e3", "-0", "1E+2", "0.5e-3", "12345678901234567890", "-12.50"]
        let value = try parse("[" + literals.joined(separator: ", ") + "]")
        #expect(value == .array(literals.map { .number($0) }))
        #expect(value.serialized() == "[\n" + literals.map { "  " + $0 }.joined(separator: ",\n") + "\n]")
    }

    @Test func escapesAndUnicodeRoundTrip() throws {
        let input = #"{"s": "a\/b \u00e9 \ud83d\ude00 \"q\" \\ \u0001 \u001F \n\t\b\f\r \u2028 \u007f"}"#
        let value = try parse(input)
        #expect(value["s"] == .string("a/b é 😀 \"q\" \\ \u{01} \u{1F} \n\t\u{08}\u{0C}\r \u{2028} \u{7F}"))
        // What `JSON.stringify` writes for the same string (checked with Node).
        let expected = "{\n  \"s\": \"a/b é 😀 \\\"q\\\" \\\\ \\u0001 \\u001f \\n\\t\\b\\f\\r \u{2028} \u{7F}\"\n}"
        #expect(value.serialized() == expected)
        #expect(try parse(expected) == value)
    }

    @Test func foundationLayoutIsDetectedAndKept() throws {
        let object: [String: Any] = [
            "path": "/usr/bin/env", "empty": [Any](), "none": [String: Any](), "list": [1, ["k": true]],
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        let (value, layout) = try OrderedJSON.parseWithLayout(data)
        #expect(layout == .foundation)
        #expect(value.serialized(layout) == String(decoding: data, as: UTF8.self))
    }

    @Test func indentIsReadFromTheFile() throws {
        let text = "{\n    \"a\": [\n        1\n    ]\n}"
        let (value, layout) = try OrderedJSON.parseWithLayout(Data(text.utf8))
        #expect(layout.indent == 4)
        #expect(value.serialized(layout) == text)
    }

    @Test(arguments: [
        "", "   ", "{", "{\"a\": 1,}", "[1, 2,]", "{\"a\": 1} // note", "/* c */ {}", "{\"a\": 1 /* c */}",
        "[01]", "[1.]", "[.5]", "[+1]", "[-]", "[1e]", "{'a': 1}", "{a: 1}", "[\"tab\there\"]",
        "[\"\\ud800\"]", "[\"\\udc00\"]", "[\"\\ud800\\u0041\"]", "[\"\\x41\"]", "[\"\\u12G4\"]",
        "{} x", "[NaN]", "[Infinity]", "[True]", "[nul]", "\u{FEFF}{}", "{\"a\" 1}", "[1 2]",
    ])
    func invalidInputThrows(text: String) {
        #expect(throws: OrderedJSON.ParseError.self) { try OrderedJSON.parse(Data(text.utf8)) }
    }

    @Test func duplicateKeysThrow() {
        #expect(throws: OrderedJSON.ParseError.duplicateKey) {
            try OrderedJSON.parse(Data(#"{"a": 1, "b": {"c": 1, "c": 2}}"#.utf8))
        }
    }

    @Test func invalidUTF8Throws() {
        let bytes: [UInt8] = [0x5B, 0x22, 0xC3, 0x28, 0x22, 0x5D]  // ["\xC3("]
        #expect(throws: OrderedJSON.ParseError.self) { try OrderedJSON.parse(Data(bytes)) }
    }

    @Test func deepNestingThrowsInsteadOfOverflowing() {
        let text = String(repeating: "[", count: 1000) + String(repeating: "]", count: 1000)
        #expect(throws: OrderedJSON.ParseError.tooDeep) { try OrderedJSON.parse(Data(text.utf8)) }
    }

    @Test func scalarsAndEmptyContainers() throws {
        #expect(try parse(" true ") == .bool(true))
        #expect(try parse("null") == .null)
        #expect(try parse("\"\"") == .string(""))
        #expect(try parse("{ }").serialized() == "{}")
        #expect(try parse("[\n]").serialized() == "[]")
        #expect(try parse("\"\\u0000\"") == .string("\u{0}"))
    }
}
