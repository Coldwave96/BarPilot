import XCTest

final class JSONValueTests: XCTestCase {
    private func parse(_ text: String) throws -> JSONValue { try JSONValue.parse(text) }

    // MARK: Parser

    func testScalarsAndNumbers() throws {
        XCTAssertEqual(try parse("null"), .null)
        XCTAssertEqual(try parse("true"), .bool(true))
        XCTAssertEqual(try parse(" false "), .bool(false))
        XCTAssertEqual(try parse("\"hi\""), .string("hi"))

        XCTAssertEqual(try parse("53"), .int(53))
        XCTAssertEqual(try parse("-7"), .int(-7))
        XCTAssertEqual(try parse("0"), .int(0))
        XCTAssertEqual(try parse("2.0"), .double(2.0))
        XCTAssertEqual(try parse("1e3"), .double(1000))
        XCTAssertEqual(try parse("-1.5E-2"), .double(-0.015))
        XCTAssertEqual(try parse("9223372036854775807"), .int(Int64.max))
        XCTAssertEqual(try parse("-9223372036854775808"), .int(Int64.min))
        // Exceeds Int64 -> falls back to double instead of failing.
        XCTAssertEqual(try parse("9223372036854775808"), .double(9223372036854775808))

        for bad in ["01", "-", "1.", ".5", "1e", "1e+", "--1", "+1", "1e999", "0x10"] {
            XCTAssertThrowsError(try parse(bad), bad)
        }
        XCTAssertThrowsError(try parse("[01]")) { error in
            XCTAssertEqual(error as? JSONParseError, .invalidNumber("01", line: 1, column: 2))
        }
    }

    func testNestingKeyOrderAndDuplicateKeys() throws {
        let value = try parse(#"{"b": [1, {"x": null}], "a": {}, "c": []}"#)
        let object = try XCTUnwrap(value.objectValue)
        XCTAssertEqual(object.keys, ["b", "a", "c"])
        XCTAssertEqual(object["b"]?.arrayValue?.count, 2)
        XCTAssertEqual(object["a"], .object(JSONObject()))
        XCTAssertEqual(object["c"], .array([]))

        // Duplicate keys: last value wins while preserving first position.
        let dup = try XCTUnwrap(try parse(#"{"a": 1, "b": 2, "a": 3}"#).objectValue)
        XCTAssertEqual(dup.keys, ["a", "b"])
        XCTAssertEqual(dup["a"], .int(3))
    }

    func testCommentsAndTrailingCommas() throws {
        let text = """
        // leading
        [
          1, // one
          /* two
             lines */ 2,
          "http://example.com/*x*/ // y",
        ] // end
        """
        XCTAssertEqual(try parse(text), .array([.int(1), .int(2), .string("http://example.com/*x*/ // y")]))
        XCTAssertEqual(try parse(#"{"a": 1,}"#).objectValue?["a"], .int(1))
        for bad in ["[,]", "[1,,2]", "{,}"] {
            XCTAssertThrowsError(try parse(bad), bad)
        }

        XCTAssertTrue(JSONValue.containsComments("[] // x"))
        XCTAssertTrue(JSONValue.containsComments("[ /* x */ ]"))
        XCTAssertFalse(JSONValue.containsComments(#"["http://a/b", "/* x */", "esc \" // y"]"#))
        XCTAssertFalse(JSONValue.containsComments("[1, 2]"))
        XCTAssertFalse(JSONValue.containsComments(#"["unterminated // "#))
    }

    func testStringEscapesUnicodeAndBOM() throws {
        XCTAssertEqual(try parse(#""a\"b\\c\/d\b\f\n\r\t""#), .string("a\"b\\c/d\u{08}\u{0C}\n\r\t"))
        XCTAssertEqual(try parse(#""\u00E9A""#), .string("éA"))
        XCTAssertEqual(try parse(#""\uD83D\uDE00""#), .string("😀"))
        XCTAssertEqual(try parse(#""\u0000""#), .string("\u{0}"))
        XCTAssertEqual(try parse("\u{FEFF}[\"☕️ ü 日本\"]"), .array([.string("☕️ ü 日本")]))

        for bad in [#""\x""#, #""\u12""#, #""\uZZZZ""#, #""\uD83D""#, #""\uD83Dx""#, #""\uDE00""#, #""\uD83DA""#] {
            XCTAssertThrowsError(try parse(bad), bad) { error in
                guard case .invalidEscape? = error as? JSONParseError else {
                    return XCTFail("\(bad): \(error)")
                }
            }
        }
        XCTAssertThrowsError(try parse("\"a\nb\""))
    }

    func testMalformedInputsAndErrorPositions() {
        XCTAssertThrowsError(try parse("[1,\n  2,\n  x]")) { error in
            XCTAssertEqual(error as? JSONParseError, .unexpectedCharacter("x", line: 3, column: 3))
        }
        XCTAssertThrowsError(try parse("{\"a\": 1} extra")) { error in
            XCTAssertEqual(error as? JSONParseError, .unexpectedCharacter("e", line: 1, column: 10))
        }
        // Column counts characters, not UTF-8 bytes.
        XCTAssertThrowsError(try parse("[\"日本\", ?]")) { error in
            XCTAssertEqual(error as? JSONParseError, .unexpectedCharacter("?", line: 1, column: 8))
        }
        XCTAssertThrowsError(try parse("[1, 2")) { XCTAssertEqual($0 as? JSONParseError, .unexpectedEnd) }
        XCTAssertThrowsError(try parse("")) { XCTAssertEqual($0 as? JSONParseError, .unexpectedEnd) }
        XCTAssertThrowsError(try parse("/* open")) { XCTAssertEqual($0 as? JSONParseError, .unexpectedEnd) }
        XCTAssertThrowsError(try parse("[1] / 2"))
        XCTAssertNotNil(JSONParseError.unexpectedEnd.errorDescription)

        for malformed in ["{", "}", "[", "]", "\"", "\\", "/", "//", "/*", "*/", "{\"a\":", "tru", "nul",
                          "\u{0}", "{\"a\":\"\\u", "[\"\\uD800", "{1:2}", "[}", "'x'"] {
            XCTAssertThrowsError(try parse(malformed), malformed)
        }
    }

    func testNestingDepthBoundary() {
        let atLimit = String(repeating: "[", count: 512) + String(repeating: "]", count: 512)
        XCTAssertNoThrow(try parse(atLimit))
        let overLimit = String(repeating: "[", count: 513) + String(repeating: "]", count: 513)
        XCTAssertThrowsError(try parse(overLimit))
    }

    // MARK: Serializer & Round Trip

    func testPrettyFormattingAndEscaping() {
        let value = JSONValue.array([
            .object(JSONObject(pairs: [
                ("type", .string("a")),
                ("n", .int(1)),
                ("list", .array([.int(1), .int(2)])),
                ("empty", .array([])),
                ("obj", .object(JSONObject())),
            ])),
        ])
        let expected = """
        [
          {
            "type": "a",
            "n": 1,
            "list": [
              1,
              2
            ],
            "empty": [],
            "obj": {}
          }
        ]

        """
        XCTAssertEqual(value.serialized(), expected)
        XCTAssertTrue(value.serialized(indent: 4).contains("\n    {\n        \"type\""))
        XCTAssertEqual(JSONValue.array([]).serialized(), "[]\n")

        let escaped = JSONValue.string("a\"b\\c/d é 😀 \n\t\u{01}\u{1F}")
        XCTAssertEqual(escaped.serialized(), "\"a\\\"b\\\\c/d é 😀 \\n\\t\\u0001\\u001F\"\n")
    }

    func testDoublesStayDoubles() throws {
        XCTAssertEqual(JSONValue.double(2.0).serialized(), "2.0\n")
        XCTAssertEqual(JSONValue.int(2).serialized(), "2\n")
        XCTAssertEqual(try parse(JSONValue.double(2.0).serialized()), .double(2.0))
        XCTAssertEqual(JSONValue.double(.infinity).serialized(), "null\n")
        for d in [0.1, 1e20, 1e-7, Double.leastNonzeroMagnitude, Double.greatestFiniteMagnitude, -0.0, 123456789.123456789] {
            XCTAssertEqual(try parse(JSONValue.double(d).serialized()), .double(d), "\(d)")
        }
    }

    func testDeterministicRoundTripAcrossIndents() throws {
        let document = JSONValue.object(JSONObject(pairs: [
            ("z", .int(Int64.max)),
            ("a", .int(Int64.min)),
            ("m", .double(2.0)),
            ("frac", .double(-123.456)),
            ("flag", .bool(true)),
            ("empty", .null),
            ("text", .string("a\"b\\c\n\t\u{01} // /* x */ é 日本 😀")),
            ("nested", .array([
                .object(JSONObject(pairs: [("k2", .array([])), ("k1", .object(JSONObject()))])),
                .bool(false),
            ])),
        ]))
        for indent in [0, 2, 4] {
            let reparsed = try parse(document.serialized(indent: indent))
            XCTAssertEqual(reparsed, document)
            XCTAssertEqual(reparsed.objectValue?.keys, document.objectValue?.keys)
        }
    }

    // MARK: Accessors

    func testAccessors() {
        XCTAssertEqual(JSONValue.int(3).doubleValue, 3)
        XCTAssertEqual(JSONValue.double(3.0).intValue, 3)
        XCTAssertNil(JSONValue.double(3.5).intValue)
        XCTAssertNil(JSONValue.double(1e20).intValue)
        XCTAssertEqual(JSONValue.string("False").boolValue, false)
        XCTAssertNil(JSONValue.string("x").boolValue)

        var object = JSONObject(pairs: [("a", .int(1))])
        object["a"] = .int(2)
        object["b"] = .int(3)
        object["a"] = nil
        XCTAssertEqual(object.keys, ["b"])
    }
}
