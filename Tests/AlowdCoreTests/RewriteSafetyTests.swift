import Foundation
import Testing
@testable import AlowdCore

private final class SafetyRewriteClient: OllamaHTTPClient, @unchecked Sendable {
    let transform: @Sendable (String) -> String
    init(_ transform: @escaping @Sendable (String) -> String) { self.transform = transform }
    func generate(prompt: String, config: OllamaConfig) async throws -> String {
        let text = prompt.components(separatedBy: "<<<BEGIN_TRANSCRIPT>>>\n").last?
            .components(separatedBy: "\n<<<END_TRANSCRIPT>>>").first ?? ""
        return transform(text)
    }
}

struct RewriteSafetyTests {
    private func process(_ text: String, reply: String, mode: WritingMode = .myVoiceCasual,
                         dictionary: [DictionaryTerm] = [], snippets: [Snippet] = []) async throws -> String {
        let processor = OllamaPostProcessor(config: .default, client: SafetyRewriteClient { _ in reply }, fallback: RuleBasedPostProcessor())
        return try await processor.process(PostProcessingInput(rawText: text, mode: mode, dictionary: dictionary, snippets: snippets))
    }

    @Test(arguments: [
        ("Send 50 dollars to Pierre.", "Send 500 dollars to Pierre."),
        ("Send 50 dollars to Pierre.", "Send 50 dollars to Paul."),
        ("Send it tomorrow.", ""),
        ("Send it tomorrow.", "   \n"),
        ("I like this design.", "I this design."),
        ("Do not publish the announcement.", "Publish the announcement."),
        ("Keep /Users/nick/FLO unchanged.", "Keep /Users/nick/OTHER unchanged."),
        ("Email hello@example.com.", "Email other@example.com."),
        ("Keep invoice_id unchanged.", "Keep invoice_number unchanged."),
        ("Keep invoiceId unchanged.", "Keep invoiceNumber unchanged."),
        ("Send 50 dollars.", "Send 50 euros."),
        ("Run rg --files.", "Run rg --hidden."),
        ("Keep \"leave it here\" unchanged.", "Keep \"put it there\" unchanged."),
        ("It's not Thursday, it's Wednesday.", "It's Wednesday."),
    ])
    func rejectsDestructiveRewrites(_ pair: (String, String)) async throws {
        #expect(try await process(pair.0, reply: pair.1) == pair.0)
    }

    @Test func explicitValueRepairStillWorks() async throws {
        #expect(try await process("Send 50 dollars, sorry, 60 dollars.", reply: "Send 60 dollars.") == "Send 60 dollars.")
        #expect(try await process("Send it to Paul, sorry, to Pierre.", reply: "Send it to Pierre.") == "Send it to Pierre.")
    }

    @Test func aRepairDoesNotPermitInventingAValue() async throws {
        let raw = "Send 50 dollars, sorry, 60 dollars."
        #expect(try await process(raw, reply: "Send 600 dollars.") == raw)
    }

    @Test func aRepairDoesNotExemptAnIndependentNegation() async throws {
        let raw = "Do not publish it. Send 50 dollars, sorry, 60 dollars."
        #expect(try await process(raw, reply: "Publish it. Send 60 dollars.") == raw)
    }

    @Test func rawDictionaryMatchesRulesWithOllamaEnabled() async throws {
        let dictionary = [DictionaryTerm(phrase: "tag ada", replacement: "Tagada", source: "manual")]
        #expect(try await process("tag ada", reply: "unused", mode: .raw, dictionary: dictionary) == "Tagada")
    }

    @Test func dictionaryCasingIsDeterministicAfterRewrite() async throws {
        let dictionary = [DictionaryTerm(phrase: "tag ada", replacement: "Tagada", source: "manual")]
        #expect(try await process("Ask tag ada.", reply: "Ask tagada.", dictionary: dictionary) == "Ask Tagada.")
    }

    @Test func snippetsSurviveCleanupVerbatim() async throws {
        let expansion = "um, I like this.\nRun /tmp/demo --dry-run — exactly."
        let client = SafetyRewriteClient { $0.replacingOccurrences(of: "um send", with: "Send") }
        let processor = OllamaPostProcessor(config: .default, client: client, fallback: RuleBasedPostProcessor())
        let input = PostProcessingInput(rawText: "um send my signature", mode: .myVoiceCasual, dictionary: [], snippets: [Snippet(trigger: "my signature", expansion: expansion)])
        #expect(try await processor.process(input) == "Send \(expansion)")
        #expect(try await RuleBasedPostProcessor().process(input) == "send \(expansion)")
    }

    @Test func missingSnippetFallsBackToTheExpansion() async throws {
        #expect(try await process("my signature", reply: "my signature", snippets: [Snippet(trigger: "my signature", expansion: "Regards, Nick")]) == "Regards, Nick")
    }

    @Test func snippetMatchesWholeWordsAndDoesNotCascade() async throws {
        let input = PostProcessingInput(rawText: "catalog cat", mode: .myVoiceCasual, dictionary: [], snippets: [Snippet(trigger: "cat", expansion: "dog"), Snippet(trigger: "dog", expansion: "wrong")])
        #expect(try await RuleBasedPostProcessor().process(input) == "catalog dog")
    }

    @Test(arguments: [WritingMode.myVoiceCasual, .myVoicePro])
    func ordinaryWritingPreservesLiteralPhrases(_ mode: WritingMode) async throws {
        let raw = "I like this slash that, and you know the answer."
        #expect(try await RuleBasedPostProcessor().process(PostProcessingInput(rawText: raw, mode: mode, dictionary: [], snippets: [])) == raw)
    }
}
