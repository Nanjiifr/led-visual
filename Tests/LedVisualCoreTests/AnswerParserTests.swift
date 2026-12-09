import XCTest
@testable import LedVisualCore

final class AnswerParserTests: XCTestCase {
    func testSingleNumberAnswers() {
        XCTAssertEqual(AnswerParser.parse("1"), [1])
        XCTAssertEqual(AnswerParser.parse("  3\n"), [3])
        XCTAssertEqual(AnswerParser.parse("`4`"), [4])
        XCTAssertEqual(AnswerParser.parse("12"), [12])
    }

    func testMultiSelectAnswers() {
        XCTAssertEqual(AnswerParser.parse("1,3"), [1, 3])
        XCTAssertEqual(AnswerParser.parse("1, 3, 4"), [1, 3, 4])
        XCTAssertEqual(AnswerParser.parse("4, 2, 2"), [2, 4])
        XCTAssertEqual(AnswerParser.parse("1 and 3"), [1, 3])
        XCTAssertEqual(AnswerParser.parse("2 5"), [2, 5])
    }

    func testLetterAndLabeledFallbacks() {
        XCTAssertEqual(AnswerParser.parse("C"), [3])
        XCTAssertEqual(AnswerParser.parse("A, C"), [1, 3])
        XCTAssertEqual(AnswerParser.parse("The correct answer is 3."), [3])
        XCTAssertEqual(AnswerParser.parse("Correct options: 1, 4"), [1, 4])
        XCTAssertEqual(AnswerParser.parse("Reasoning...\n2, 3"), [2, 3])
    }

    func testFailureAndInvalidOutputs() {
        XCTAssertNil(AnswerParser.parse(""))
        XCTAssertNil(AnswerParser.parse("NONE"))
        XCTAssertNil(AnswerParser.parse("none"))
        XCTAssertNil(AnswerParser.parse("ERROR"))
        XCTAssertNil(AnswerParser.parse("0"))
        XCTAssertNil(AnswerParser.parse("2026"))
        XCTAssertNil(AnswerParser.parse("No multiple choice question visible."))
    }

    func testParseQuestionAutoDetectsMCQAndWrittenAnswers() {
        XCTAssertEqual(AnswerParser.parseQuestion("MCQ: 3"), .mcq([3]))
        XCTAssertEqual(AnswerParser.parseQuestion("mcq: 1, 4"), .mcq([1, 4]))
        XCTAssertEqual(AnswerParser.parseQuestion("2"), .mcq([2]))
        XCTAssertEqual(AnswerParser.parseQuestion("TEXT: Photosynthesis converts light into chemical energy."), .written("Photosynthesis converts light into chemical energy."))
        XCTAssertEqual(
            AnswerParser.parseQuestion("TEXT:\n```\nfunc add(a: Int, b: Int) -> Int {\n    return a + b\n}\n```"),
            .written("func add(a: Int, b: Int) -> Int {\n    return a + b\n}")
        )
        XCTAssertEqual(
            AnswerParser.parseQuestion("Paris is the capital of France."),
            .written("Paris is the capital of France.")
        )
        XCTAssertNil(AnswerParser.parseQuestion("NONE"))
        XCTAssertNil(AnswerParser.parseQuestion("TEXT: NONE"))
        XCTAssertNil(AnswerParser.parseQuestion(""))
    }

    func testParseQuestionHandlesMultipleFields() {
        XCTAssertEqual(
            AnswerParser.parseQuestion(#"FIELDS: ["Paris", "Lyon", "Marseille"]"#),
            .writtenFields(["Paris", "Lyon", "Marseille"])
        )
        XCTAssertEqual(
            AnswerParser.parseQuestion("FIELDS:\n```json\n[\"42\", \"true\"]\n```"),
            .writtenFields(["42", "true"])
        )
        XCTAssertEqual(
            AnswerParser.parseQuestion(#"FIELDS: [12, 3.5]"#),
            .writtenFields(["12", "3.5"])
        )
        XCTAssertEqual(
            AnswerParser.parseQuestion(#"FIELDS: ["only one"]"#),
            .written("only one")
        )
        XCTAssertEqual(
            AnswerParser.parseQuestion("TEXT: first[[TAB]]second[[TAB]]third"),
            .writtenFields(["first", "second", "third"])
        )
        XCTAssertNil(AnswerParser.parseQuestion(#"FIELDS: ["", "  "]"#))
        XCTAssertNil(AnswerParser.parseQuestion("FIELDS: not valid json"))
    }
}
