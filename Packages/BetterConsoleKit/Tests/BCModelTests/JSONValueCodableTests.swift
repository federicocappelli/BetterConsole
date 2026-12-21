import Foundation
import Testing
import BCModel

@Suite struct JSONValueCodableTests {
    @Test func roundTrip() throws {
        let value: JSONValue = .object([
            "s": .string("x"), "i": .number(1), "d": .number(1.5), "b": .bool(true), "n": .null,
            "a": .array([.number(2), .object(["k": .string("v")])]),
        ])
        let data = try JSONEncoder().encode(value)
        #expect(try JSONDecoder().decode(JSONValue.self, from: data) == value)
    }

    @Test func wholeNumbersEncodeAsIntegers() throws {
        let data = try JSONEncoder().encode(JSONValue.array([.number(1), .number(-42)]))
        #expect(String(decoding: data, as: UTF8.self) == "[1,-42]")
    }
}
