import Foundation

public enum QuestionAnswer: Equatable, Sendable {
    case mcq([Int])
    case written(String)
    case writtenFields([String])
}

public enum AnswerParser {
    /// Maximum reasonable MCQ option index (prevents accidental 4-digit years or stray numbers).
    public static let maxOptionNumber = 20

    /// Parses raw model output into either an MCQ option list or a plain-text written answer.
    /// Returns `nil` if the output indicates failure/no question or cannot be reliably parsed.
    public static func parseQuestion(_ rawText: String) -> QuestionAnswer? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let upper = trimmed
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "*", with: "")
            .uppercased()
        if isFailureToken(upper) {
            return nil
        }

        // Explicit "MCQ: ..." prefix
        if let mcqBody = stripPrefix("MCQ:", from: trimmed) {
            guard let parsed = parse(mcqBody) else { return nil }
            return .mcq(parsed)
        }

        // Explicit "FIELDS: [...]" prefix for multi-field written answers
        if let fieldsBody = stripPrefix("FIELDS:", from: trimmed) {
            guard let fields = parseFieldsArray(fieldsBody), !fields.isEmpty else { return nil }
            return fields.count == 1 ? .written(fields[0]) : .writtenFields(fields)
        }

        // Explicit "TEXT: ..." prefix (also supports "[[TAB]]" separator if emitted)
        if let textBody = stripPrefix("TEXT:", from: trimmed) {
            return parseWrittenOrFields(textBody)
        }

        // Unprefixed fallback: if it cleanly parses as MCQ indices/letters, treat as MCQ
        if let parsedMCQ = parse(trimmed) {
            return .mcq(parsedMCQ)
        }

        // Otherwise treat as a written answer if it isn't a refusal/no-question message
        return parseWrittenOrFields(trimmed)
    }

    /// Parses raw model output into sorted, deduplicated 1-based answer indices (e.g. `[3]` or `[1, 3]`).
    /// Returns `nil` if the output indicates failure/no question or cannot be reliably parsed.
    public static func parse(_ rawText: String) -> [Int]? {
        let cleaned = rawText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "*", with: "")

        guard !cleaned.isEmpty else { return nil }

        let upper = cleaned.uppercased()
        if upper == "NONE" || upper == "ERROR" || upper == "UNKNOWN" || upper == "N/A" || upper == "0" {
            return nil
        }

        // 1. Strict full-string match of numbers separated by commas, semicolons, "and", or whitespace
        if let strict = parseStrictNumberList(cleaned) {
            return strict
        }

        // 2. Check the last non-empty line (models occasionally echo reasoning then put the final answer last)
        let lines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let lastLine = lines.last, lastLine != cleaned {
            let lastUpper = lastLine.uppercased()
            if lastUpper == "NONE" || lastUpper == "ERROR" || lastUpper == "UNKNOWN" {
                return nil
            }
            if let strictLast = parseStrictNumberList(lastLine) {
                return strictLast
            }
            if let lettersLast = parseStrictLetterList(lastLine) {
                return lettersLast
            }
        }

        // 3. Strict letter list fallback (e.g. "B" -> [2], "A, C" -> [1, 3])
        if let letters = parseStrictLetterList(cleaned) {
            return letters
        }

        // 4. Explicit answer phrase extraction (e.g. "Answer: 1, 3" or "Correct options are 2 and 4")
        if let extracted = parseLabeledAnswer(cleaned) {
            return extracted
        }

        return nil
    }

    private static func parseStrictNumberList(_ text: String) -> [Int]? {
        let normalized = text
            .replacingOccurrences(of: #"\band\b"#, with: ",", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "&", with: ",")

        let pattern = #"^\s*\d+(?:\s*[,;/\s]\s*\d+)*\s*\.?\s*$"#
        guard normalized.range(of: pattern, options: .regularExpression) != nil else {
            return nil
        }

        let numbers = extractValidNumbers(from: normalized)
        return numbers.isEmpty ? nil : numbers
    }

    private static func parseStrictLetterList(_ text: String) -> [Int]? {
        let normalized = text
            .replacingOccurrences(of: #"\band\b"#, with: ",", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "&", with: ",")

        let pattern = #"^\s*[A-Ja-j](?:\s*[,;/\s]\s*[A-Ja-j])*\s*\.?\s*$"#
        guard normalized.range(of: pattern, options: .regularExpression) != nil else {
            return nil
        }

        let letters = normalized.uppercased().unicodeScalars.compactMap { scalar -> Int? in
            guard scalar.value >= 65 && scalar.value <= 74 else { return nil } // A..J -> 1..10
            return Int(scalar.value - 64)
        }
        let sorted = Array(Set(letters)).sorted()
        return sorted.isEmpty ? nil : sorted
    }

    private static func parseLabeledAnswer(_ text: String) -> [Int]? {
        let regexPattern = #"(?i)(?:final\s+answer|correct\s+answers?|correct\s+options?|answers?|options?)\s*(?:is|are|:|=)?\s*([0-9][0-9,\s&and;/]*)"#
        guard let regex = try? NSRegularExpression(pattern: regexPattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: range)
        guard let lastMatch = matches.last,
              lastMatch.numberOfRanges >= 2,
              let captureRange = Range(lastMatch.range(at: 1), in: text) else {
            return nil
        }
        let captured = String(text[captureRange])
        let numbers = extractValidNumbers(from: captured)
        return numbers.isEmpty ? nil : numbers
    }

    private static func extractValidNumbers(from text: String) -> [Int] {
        guard let regex = try? NSRegularExpression(pattern: #"\d+"#) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let rawNumbers: [Int] = regex.matches(in: text, range: range).compactMap { match in
            guard let r = Range(match.range, in: text),
                  let val = Int(text[r]),
                  val >= 1 && val <= maxOptionNumber else {
                return nil
            }
            return val
        }
        return Array(Set(rawNumbers)).sorted()
    }

    private static func isFailureToken(_ upper: String) -> Bool {
        let normalized = upper.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized == "NONE"
            || normalized == "ERROR"
            || normalized == "UNKNOWN"
            || normalized == "N/A"
            || normalized == "0"
    }

    private static func stripPrefix(_ prefix: String, from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= prefix.count else { return nil }
        let idx = trimmed.index(trimmed.startIndex, offsetBy: prefix.count)
        if trimmed[..<idx].caseInsensitiveCompare(prefix) == .orderedSame {
            return String(trimmed[idx...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private static func cleanWrittenText(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip a single outer markdown code fence if the entire answer was fenced
        if result.hasPrefix("```"), result.hasSuffix("```"), result.count >= 6 {
            let lines = result.components(separatedBy: .newlines)
            if lines.count >= 2, lines.first?.hasPrefix("```") == true, lines.last?.trimmingCharacters(in: .whitespaces) == "```" {
                result = lines.dropFirst().dropLast().joined(separator: "\n")
                    .trimmingCharacters(in: .newlines)
            }
        }

        return result
    }

    private static func parseWrittenOrFields(_ text: String) -> QuestionAnswer? {
        let cleaned = cleanWrittenText(text)
        guard !cleaned.isEmpty, !isFailureToken(cleaned.uppercased()) else { return nil }

        if cleaned.contains("[[TAB]]") {
            let parts = cleaned
                .components(separatedBy: "[[TAB]]")
                .map { cleanWrittenText($0) }
            guard parts.contains(where: { !$0.isEmpty }) else { return nil }
            return parts.count == 1 ? .written(parts[0]) : .writtenFields(parts)
        }

        return .written(cleaned)
    }

    private static func parseFieldsArray(_ text: String) -> [String]? {
        let cleaned = cleanWrittenText(text)
        guard let data = cleaned.data(using: .utf8),
              let rawArray = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            return nil
        }

        let fields: [String] = rawArray.compactMap { item in
            switch item {
            case let str as String:
                return cleanWrittenText(str)
            case let num as NSNumber:
                if CFGetTypeID(num) == CFBooleanGetTypeID() {
                    return num.boolValue ? "true" : "false"
                }
                return num.stringValue
            default:
                return nil
            }
        }

        guard fields.contains(where: { !$0.isEmpty }) else { return nil }
        return fields
    }
}
