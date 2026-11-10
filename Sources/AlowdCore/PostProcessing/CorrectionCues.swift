import Foundation

/// Shared by grouping and retention: French discourse fillers alone must not
/// reopen chunks or exempt ordinary sentences from deletion protection.
enum CorrectionCues {
    private static let french = #"non\b|pardon\b|je veux dire\b|enfin non\b|plutôt\b|ou plutôt\b|attends\b|en fait non\b"#
    private static let opening = #"no\b|sorry\b|actually\b|wait\b|i mean\b|i meant\b|make that\b|on second thought\b|correction\b|it['’]s actually\b|it is actually\b"#
    private static let repair = #"no,|sorry\b|i mean\b|i meant\b|wait,|actually\b|make that\b|on second thought\b|correction\b"#

    static func opensRepair(_ text: String) -> Bool {
        matches(text.trimmingCharacters(in: .whitespacesAndNewlines), pattern: "^(\(opening)|\(french))")
    }

    static func containsRepair(_ text: String) -> Bool {
        matches(text, pattern: "\\b(\(repair)|\(french))")
    }

    private static func matches(_ text: String, pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
