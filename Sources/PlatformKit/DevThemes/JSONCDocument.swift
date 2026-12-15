import Foundation

/// A minimal reader and editor for a JSONC document (JSON with comments and trailing commas) whose
/// root is an object, as VS Code and Cursor use for settings.json. Edits replace, insert or remove the
/// bytes of one top-level member only, so comments and formatting elsewhere are kept byte for byte.
/// A document it cannot parse is refused.
struct JSONCDocument {
    struct Member {
        var key: String
        var keyStart: Int
        var valueStart: Int
        var valueEnd: Int
        /// Index of the comma after the value, if any.
        var commaIndex: Int?
    }

    private(set) var bytes: [UInt8]
    private var openBrace = 0
    private var closeBrace = 0
    private var members: [Member] = []

    /// Parses `bytes`. A blank or comment-only document is treated as an empty object.
    init(_ bytes: [UInt8]) throws {
        var scanner = Scanner(b: bytes)
        try scanner.skipTrivia()
        if scanner.peek() == nil {
            var base = bytes
            if let last = base.last, last != lf { base.append(lf) }
            self.bytes = base + Array("{\n}\n".utf8)
        } else {
            self.bytes = bytes
        }
        try parse()
    }

    /// The raw JSON text of a top-level value, or nil if the key is absent. The last duplicate wins,
    /// as in VS Code.
    func rawValue(of key: String) -> String? {
        members.last { $0.key == key }.map { String(decoding: bytes[$0.valueStart..<$0.valueEnd], as: UTF8.self) }
    }

    /// Replaces the value of `key`, or inserts it after the last member.
    mutating func set(_ key: String, rawValue: String) throws {
        let value = Array(rawValue.utf8)
        if let member = members.last(where: { $0.key == key }) {
            bytes.replaceSubrange(member.valueStart..<member.valueEnd, with: value)
        } else {
            let entry = indent + Array("\(try Self.literal(key)): ".utf8) + value
            if let last = members.last {
                bytes.insert(contentsOf: [comma, lf] + entry, at: last.valueEnd)
            } else {
                let multiline = bytes[(openBrace + 1)..<closeBrace].contains(lf)
                bytes.insert(contentsOf: [lf] + entry + (multiline ? [] : [lf]), at: openBrace + 1)
            }
        }
        try parse()
    }

    /// Removes the member `key` and its comma. Used only to take back a key Halflit added.
    mutating func remove(_ key: String) throws {
        guard let k = members.lastIndex(where: { $0.key == key }) else { return }
        let member = members[k]
        // From the end of the previous value (or the open brace) to this key: only whitespace and the
        // separating comma means nothing of the user's sits in between.
        let gapStart = k > 0 ? members[k - 1].valueEnd : openBrace + 1
        let cleanGap = bytes[gapStart..<member.keyStart].allSatisfy { isWhitespace($0) || $0 == comma }
        if cleanGap, k > 0 || member.commaIndex == nil {
            // The exact inverse of `set` inserting after the previous value.
            bytes.removeSubrange(gapStart..<member.valueEnd)
        } else if let commaIndex = member.commaIndex {
            bytes.removeSubrange(lineStart(member.keyStart)..<lineEnd(commaIndex + 1))
        } else {
            // Last member with comments before it: keep the comments, drop the comma before it.
            bytes.removeSubrange(member.keyStart..<member.valueEnd)
            if k > 0, let previousComma = members[k - 1].commaIndex { bytes.remove(at: previousComma) }
        }
        try parse()
    }

    /// `value` encoded as a JSON literal.
    static func literal(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    // MARK: - Parsing

    private mutating func parse() throws {
        var s = Scanner(b: bytes)
        try s.skipTrivia()
        guard s.peek() == lbrace else { throw PlatformError("The settings file is not a JSON object") }
        openBrace = s.i
        s.i += 1
        members = []
        while true {
            try s.skipTrivia()
            if s.peek() == rbrace { break }
            let keyStart = s.i
            try s.string()
            guard let key = try? JSONDecoder().decode(String.self, from: Data(bytes[keyStart..<s.i])) else {
                throw s.failure
            }
            try s.skipTrivia()
            try s.expect(colon)
            try s.skipTrivia()
            let valueStart = s.i
            try s.value(depth: 1)
            var member = Member(key: key, keyStart: keyStart, valueStart: valueStart, valueEnd: s.i)
            try s.skipTrivia()
            if s.peek() == comma {
                member.commaIndex = s.i
                s.i += 1
                members.append(member)
            } else {
                members.append(member)
                guard s.peek() == rbrace else { throw s.failure }
                break
            }
        }
        closeBrace = s.i
        s.i += 1
        try s.skipTrivia()
        guard s.peek() == nil else { throw s.failure }
    }

    /// Indentation of the first member, else four spaces.
    private var indent: [UInt8] {
        guard let first = members.first else { return Array("    ".utf8) }
        let start = lineStart(first.keyStart)
        return start < first.keyStart ? Array(bytes[start..<first.keyStart]) : Array("    ".utf8)
    }

    /// The start of `p`'s line if only spaces or tabs come before `p` on it, else `p`.
    private func lineStart(_ p: Int) -> Int {
        var j = p
        while j > 0, bytes[j - 1] == space || bytes[j - 1] == tab { j -= 1 }
        return j == 0 || bytes[j - 1] == lf ? j : p
    }

    /// Just past the line break after `p` if only spaces or tabs follow `p` on its line, else `p`.
    private func lineEnd(_ p: Int) -> Int {
        var j = p
        while j < bytes.count, bytes[j] == space || bytes[j] == tab { j += 1 }
        if j < bytes.count, bytes[j] == lf { return j + 1 }
        if j + 1 < bytes.count, bytes[j] == cr, bytes[j + 1] == lf { return j + 2 }
        return p
    }
}

private let space = UInt8(ascii: " "), tab = UInt8(ascii: "\t"), lf = UInt8(ascii: "\n"), cr = UInt8(ascii: "\r")
private let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\"), slash = UInt8(ascii: "/"), star = UInt8(ascii: "*")
private let lbrace = UInt8(ascii: "{"), rbrace = UInt8(ascii: "}"), lbracket = UInt8(ascii: "["), rbracket = UInt8(ascii: "]")
private let comma = UInt8(ascii: ","), colon = UInt8(ascii: ":")

private func isWhitespace(_ c: UInt8) -> Bool { c == space || c == tab || c == lf || c == cr }

private struct Scanner {
    let b: [UInt8]
    var i = 0

    var failure: PlatformError { PlatformError("The settings file could not be read as JSON (byte \(i))") }

    func peek() -> UInt8? { i < b.count ? b[i] : nil }

    mutating func expect(_ c: UInt8) throws {
        guard peek() == c else { throw failure }
        i += 1
    }

    /// Skips whitespace, a leading byte order mark, and line and block comments.
    mutating func skipTrivia() throws {
        while let c = peek() {
            if isWhitespace(c) {
                i += 1
            } else if i == 0, b.starts(with: [0xEF, 0xBB, 0xBF]) {
                i = 3
            } else if c == slash, i + 1 < b.count, b[i + 1] == slash {
                while let d = peek(), d != lf { i += 1 }
            } else if c == slash, i + 1 < b.count, b[i + 1] == star {
                i += 2
                while !(i + 1 < b.count && b[i] == star && b[i + 1] == slash) {
                    guard i < b.count else { throw failure }
                    i += 1
                }
                i += 2
            } else {
                return
            }
        }
    }

    mutating func string() throws {
        try expect(quote)
        while let c = peek() {
            i += 1
            if c == quote { return }
            if c == backslash { i += 1 } else if c < 0x20 { throw failure }
        }
        throw failure
    }

    mutating func value(depth: Int) throws {
        guard depth < 256, let c = peek() else { throw failure }
        switch c {
        case quote: try string()
        case lbrace: try container(close: rbrace, keyed: true, depth: depth)
        case lbracket: try container(close: rbracket, keyed: false, depth: depth)
        default: try literal()
        }
    }

    private mutating func container(close: UInt8, keyed: Bool, depth: Int) throws {
        i += 1
        while true {
            try skipTrivia()
            if peek() == close { i += 1; return }
            if keyed {
                try string()
                try skipTrivia()
                try expect(colon)
                try skipTrivia()
            }
            try value(depth: depth + 1)
            try skipTrivia()
            if peek() == comma { i += 1 } else { try expect(close); return }
        }
    }

    /// true, false, null or a JSON number.
    private mutating func literal() throws {
        let start = i
        while let c = peek(), c.isLiteralByte { i += 1 }
        let text = String(decoding: b[start..<i], as: UTF8.self)
        guard ["true", "false", "null"].contains(text)
            || (text.first.map { $0 == "-" || $0.isNumber } == true
                && text.allSatisfy({ "0123456789+-.eE".contains($0) }) && Double(text) != nil) else { throw failure }
    }
}

private extension UInt8 {
    var isLiteralByte: Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self)
            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(self) || self == UInt8(ascii: "+") || self == UInt8(ascii: "-")
            || self == UInt8(ascii: ".")
    }
}
