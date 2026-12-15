import XCTest
@testable import PlatformKit

final class JSONCDocumentTests: XCTestCase {
    func doc(_ text: String) throws -> JSONCDocument { try JSONCDocument(Array(text.utf8)) }
    func text(_ doc: JSONCDocument) -> String { String(decoding: doc.bytes, as: UTF8.self) }

    func testReadsValuesAroundCommentsAndTrailingCommas() throws {
        let d = try doc("""
        // User settings
        {
            /* block */ "editor.fontSize": 13, // trailing
            "url": "http://example.com/a//b", "nested": {"a": [1, 2,], "b": null,},
            "esc": "quote \\" and \\\\",
            "editor.fontSize": 14,
        }
        """)
        XCTAssertEqual(d.rawValue(of: "editor.fontSize"), "14", "last duplicate wins")
        XCTAssertEqual(d.rawValue(of: "url"), "\"http://example.com/a//b\"")
        XCTAssertEqual(d.rawValue(of: "nested"), "{\"a\": [1, 2,], \"b\": null,}")
        XCTAssertEqual(d.rawValue(of: "esc"), "\"quote \\\" and \\\\\"")
        XCTAssertNil(d.rawValue(of: "missing"))
    }

    func testRefusesWhatItCannotParse() {
        for bad in ["[1, 2]", "{\"a\": }", "{\"a\": 1", "{\"a\" 1}", "{a: 1}", "{\"a\": tru}", "{\"a\": 1} x",
                    "{\"a\": 1 /* open", "{\"a\": \"line\nbreak\"}", "{,}", "{\"a\": 0x10}"] {
            XCTAssertThrowsError(try doc(bad), bad)
        }
    }

    func testReplacingKeepsEverythingElse() throws {
        var d = try doc("{\n    // theme\n    \"workbench.colorTheme\": \"Default Dark+\", // mine\n    \"a\": 1\n}\n")
        try d.set("workbench.colorTheme", rawValue: "\"Solarized Light\"")
        XCTAssertEqual(text(d), "{\n    // theme\n    \"workbench.colorTheme\": \"Solarized Light\", // mine\n    \"a\": 1\n}\n")
    }

    func testInsertMatchesIndentAndRemoveUndoesIt() throws {
        for original in ["{\n\t\"a\": 1\n}\n", "{\n    \"a\": 1, // c\n}", "{\n  \"a\": 1,\n  \"b\": [\n    2\n  ]\n}\n", "{}", "{\n}\n", "{ /* c */ }"] {
            var d = try doc(original)
            try d.set("new.key", rawValue: "true")
            try d.set("other", rawValue: "\"x\"")
            XCTAssertEqual(d.rawValue(of: "new.key"), "true", original)
            XCTAssertEqual(d.rawValue(of: "other"), "\"x\"", original)
            _ = try doc(text(d)) // still parses
            try d.remove("new.key")
            try d.remove("other")
            // A one-line empty object comes back as "{\n}"; everything else byte for byte.
            if !["{}", "{ /* c */ }"].contains(original) {
                XCTAssertEqual(text(d), original, "insert then remove gives the original bytes")
            }
            XCTAssertNil(d.rawValue(of: "new.key"))
        }
        var tabbed = try doc("{\n\t\"a\": 1\n}\n")
        try tabbed.set("b", rawValue: "2")
        XCTAssertEqual(text(tabbed), "{\n\t\"a\": 1,\n\t\"b\": 2\n}\n")
    }

    func testRemoveKeepsComments() throws {
        var d = try doc("{\n    \"a\": 1, // about a\n    // about b\n    \"b\": 2\n}")
        try d.remove("b")
        XCTAssertEqual(text(d), "{\n    \"a\": 1 // about a\n    // about b\n    \n}")
        _ = try doc(text(d))
    }

    func testBlankOrCommentOnlyFileBecomesAnObject() throws {
        var blank = try doc("")
        try blank.set("a", rawValue: "1")
        XCTAssertEqual(text(blank), "{\n    \"a\": 1\n}\n")

        var commented = try doc("// just a comment")
        try commented.set("a", rawValue: "1")
        XCTAssertEqual(text(commented), "// just a comment\n{\n    \"a\": 1\n}\n")
    }

    func testByteOrderMarkIsKept() throws {
        var d = try JSONCDocument([0xEF, 0xBB, 0xBF] + Array("{\"a\": 1}".utf8))
        try d.set("a", rawValue: "2")
        XCTAssertEqual(Array(d.bytes.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(d.rawValue(of: "a"), "2")
    }

    func testLiteralEscapes() throws {
        XCTAssertEqual(try JSONCDocument.literal("Quote \" and / slash"), "\"Quote \\\" and / slash\"")
        XCTAssertEqual(try JSONCDocument.literal(true), "true")
    }
}
