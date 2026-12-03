import Foundation

/// Conservative checks for concrete content. This is deliberately not a claim
/// to detect every semantic change. When uncertain, preserve the dictation.
enum RewriteIntegrity {
    private static let starters = Set("""
    a an the i we you he she it they this that these those there here please send
    keep use run open close make let can could would should will do does did is are
    was were be have has had so and but or then now well okay ok yes no maybe
    actually sorry wait thanks thank hello hi hey dear regards best in on at for
    to from with without if when why how what which who my our your their its
    le la les un une je nous vous il elle ils elles ce cette ces bon donc et
    merci salut alors en dans pour on peut non oui
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    private static func literals(_ text: String) -> Set<String> {
        Set(matches(#"https?://[^\s<>\"]+|[\p{L}\p{N}._%+\-]+@[\p{L}\p{N}.\-]+\.[\p{L}]{2,}|/(?:[\w.\-]+/)*[\w.\-]+|(?<!\w)--?[A-Za-z][\w\-]*(?:=[^\s]+)?|\b[\p{L}]+[_][\p{L}\p{N}_]+\b|\b\p{Ll}[\p{L}\p{N}]*\p{Lu}[\p{L}\p{N}]*\b|\b\p{N}+(?:[.,:/\-]\p{N}+)*\b|`[^`]+`|"[^"\n]+""#, in: text).map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;!?"))
        })
    }

    private static func names(_ text: String) -> Set<String> {
        Set(matches(#"\b\p{Lu}[\p{L}\p{N}]*\b"#, in: text)
            .map { $0.lowercased() }.filter { !starters.contains($0) })
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    private static func negations(_ text: String) -> Int {
        matches(#"(?i)\b(?:not|never|cannot|without|\w+n['’]t|pas|jamais|sans|não|nunca|sem)\b"#, in: text).count
    }

    private static func currencies(_ text: String) -> Set<String> {
        let normalized = text.lowercased().replacingOccurrences(of: "$", with: " usd ")
            .replacingOccurrences(of: "€", with: " eur ").replacingOccurrences(of: "£", with: " gbp ")
        return Set(matches(#"\b(?:dollars?|usd|euros?|eur|pounds?|gbp)\b"#, in: normalized).map {
            switch $0 {
            case "dollar", "dollars", "usd": "usd"
            case "euro", "euros", "eur": "eur"
            default: "gbp"
            }
        })
    }

    static func accepts(source: String, output: String) -> Bool {
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if source.range(of: #"(?i)\b(?:i|you|we|they|would|really)\s+like\b"#, options: .regularExpression) != nil,
           output.range(of: #"(?i)\blike\b"#, options: .regularExpression) == nil {
            return false
        }
        // Never invent a new exact value or proper name, even during repairs.
        guard literals(output).isSubset(of: literals(source)), names(output).isSubset(of: words(source)),
              currencies(output).isSubset(of: currencies(source)) else {
            return false
        }
        var required = ""
        let sentences = RewriteChunker.sentences(source, splittingLongSentences: false)
        for (index, sentence) in sentences.enumerated() {
            if CorrectionCues.containsRepair(sentence) {
                let pattern = #"(?i)\b(?:sorry|i mean|i meant|actually|make that|correction|no,|wait,|pardon|je veux dire|plutôt|attends|non,)\b"#
                if let regex = try? NSRegularExpression(pattern: pattern),
                   let last = regex.matches(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)).last,
                   let range = Range(last.range, in: sentence) {
                    let prefix = String(sentence[..<range.lowerBound])
                    required += " " + OllamaPostProcessor.clausesBeforeRepairedPhrase(prefix)
                    required += " " + sentence[range.upperBound...]
                } else {
                    // A cue we cannot confidently scope is not permission to
                    // delete concrete content.
                    required += " " + sentence
                }
            } else if index + 1 < sentences.count, CorrectionCues.opensRepair(sentences[index + 1]) {
                required += " " + OllamaPostProcessor.clausesBeforeRepairedPhrase(sentence)
            } else {
                required += " " + sentence
            }
        }
        return literals(required).isSubset(of: literals(output))
            && names(required).isSubset(of: words(output))
            && currencies(required).isSubset(of: currencies(output))
            && negations(output) >= negations(required)
            && negations(output) <= negations(source)
    }
}
