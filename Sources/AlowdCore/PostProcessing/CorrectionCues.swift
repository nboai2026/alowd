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

    /// The words before the first repair cue, which the repair cannot have
    /// superseded: "So when I repeat myself I would say maybe, no, …" keeps
    /// its opening clause even though the vacillation after it may go.
    static func textBeforeRepair(_ text: String) -> String? {
        text.range(of: "\\b(\(repair)|\(french))", options: [.regularExpression, .caseInsensitive])
            .map { String(text[..<$0.lowerBound]) }
    }

    private static func matches(_ text: String, pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
