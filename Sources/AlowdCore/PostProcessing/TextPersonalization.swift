import Foundation

/// Explicit user substitutions have the same meaning with or without an LLM.
/// Snippet payloads are restored only after cleanup, so their URLs, formatting,
/// commands and literal filler words cannot be rewritten.
enum TextPersonalization {
    static func pattern(for phrase: String) -> String {
        var pattern = NSRegularExpression.escapedPattern(for: phrase)
        if phrase.first?.isLetter == true || phrase.first?.isNumber == true { pattern = "\\b" + pattern }
        if phrase.last?.isLetter == true || phrase.last?.isNumber == true { pattern += "\\b" }
        return pattern
    }

    static func applyDictionary(_ text: String, dictionary: [DictionaryTerm]) -> String {
        dictionary.reduce(text) { current, term in
            let phrase = term.phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !phrase.isEmpty else { return current }
            return current.replacingOccurrences(
                of: pattern(for: phrase),
                with: NSRegularExpression.escapedTemplate(for: term.replacement),
                options: [.regularExpression, .caseInsensitive]
            )
        }
    }

    static func restoreDictionaryCasing(_ text: String, dictionary: [DictionaryTerm]) -> String {
        dictionary.reduce(text) { current, term in
            guard !term.replacement.isEmpty else { return current }
            return current.replacingOccurrences(
                of: pattern(for: term.replacement),
                with: NSRegularExpression.escapedTemplate(for: term.replacement),
                options: [.regularExpression, .caseInsensitive]
            )
        }
    }

    struct Prepared {
        let text: String
        private let replacements: [(marker: String, expansion: String)]

        init(_ text: String, snippets: [Snippet]) {
            var prefix = "ALOWDSNIPPET"
            let reserved = text + snippets.map { $0.trigger + $0.expansion }.joined(separator: "\n")
            while reserved.localizedCaseInsensitiveContains(prefix) { prefix += "X" }
            var result = text
            var replacements: [(String, String)] = []
            // Longest triggers first; an expansion is never scanned as a trigger.
            for snippet in snippets.sorted(by: { $0.trigger.count > $1.trigger.count }) {
                let trigger = snippet.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trigger.isEmpty else { continue }
                let marker = "\(prefix)\(replacements.count)END"
                let next = result.replacingOccurrences(
                    of: TextPersonalization.pattern(for: trigger), with: marker,
                    options: [.regularExpression, .caseInsensitive]
                )
                if next != result {
                    replacements.append((marker, snippet.expansion))
                    result = next
                }
            }
            self.text = result
            self.replacements = replacements
        }

        func restore(_ output: String) -> String? {
            var result = output
            for (marker, _) in replacements {
                // A model must neither lose nor duplicate an explicit expansion.
                guard output.components(separatedBy: marker).count == text.components(separatedBy: marker).count else {
                    return nil
                }
            }
            guard !replacements.isEmpty else { return result }
            let expansions = Dictionary(uniqueKeysWithValues: replacements.map { ($0.marker, $0.expansion) })
            let pattern = replacements.map { NSRegularExpression.escapedPattern(for: $0.marker) }.joined(separator: "|")
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            // Replace original ranges in reverse order, never re-scan a payload.
            for match in regex.matches(in: output, range: NSRange(output.startIndex..., in: output)).reversed() {
                guard let range = Range(match.range, in: result), let expansion = expansions[String(result[range])] else { return nil }
                result.replaceSubrange(range, with: expansion)
            }
            return result
        }
    }
}
