import Foundation

public final class RuleBasedPostProcessor: PostProcessor {
    public init() {}

    public func process(_ input: PostProcessingInput) async throws -> String {
        if input.mode == .raw {
            // Raw mode skips rewriting, but dictionary replacement rules are
            // user-requested spelling corrections and always apply.
            return TextPersonalization.applyDictionary(input.rawText, dictionary: input.dictionary)
        }

        let corrected = TextPersonalization.applyDictionary(input.rawText, dictionary: input.dictionary)
        let prepared = TextPersonalization.Prepared(corrected, snippets: input.snippets)
        var text = prepared.text
        if input.mode == .prompt { text = Self.normalizePathSpeech(text) }

        if input.mode != .prompt {
            text = removeFillers(text)
            text = collapseWhitespace(text)
        }

        if input.mode == .myVoicePro {
            text = sentenceCase(text)
        }

        return prepared.restore(text) ?? corrected
    }

    private func removeFillers(_ text: String) -> String {
        // “like” and “you know” can carry meaning; context-free deletion is
        // destructive (“I like this” / “Do you know Pierre?”).
        let fillers = ["um", "uh"]
        return fillers.reduce(text) { current, filler in
            current.replacingOccurrences(
                of: "\\b\(NSRegularExpression.escapedPattern(for: filler))\\b",
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }
    }

    static func normalizePathSpeech(_ text: String) -> String {
        text
            .replacingOccurrences(of: " slash ", with: "/")
            .replacingOccurrences(of: " dash ", with: "-")
            .replacingOccurrences(of: " underscore ", with: "_")
            .replacingOccurrences(of: " quote ", with: "\"")
    }

    private func collapseWhitespace(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func sentenceCase(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}
