import Foundation
import AlowdCore

private struct RewriteEvaluationCase: Decodable {
    let id: String
    let text: String
    let language: String?
}

/// JSON lines keep synthetic transcripts and exact outputs inspectable by the
/// scoring script. The caller chooses an ignored results file, not app history.
func emitEvaluation(_ record: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
    print("EVAL " + String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

func evaluateRewrites(casesPath: String) async throws {
    let environment = ProcessInfo.processInfo.environment
    let cases = try JSONDecoder().decode([RewriteEvaluationCase].self, from: Data(contentsOf: URL(fileURLWithPath: casesPath)))
    let runs = max(10, Int(environment["ALOWD_BENCH_RUNS"] ?? "10") ?? 10)
    let config = OllamaConfig(baseURL: URL(string: "http://127.0.0.1:11434")!, model: "qwen3.6:35b")
    let client = EvaluationHTTPClient()
    let fallback = EvaluationFallback()
    // A failed/cold model must not masquerade as a successful quality eval.
    try await client.preload(config: config)
    let processor = OllamaPostProcessor(config: config, client: client, fallback: fallback)
    _ = try await processor.process(PostProcessingInput(rawText: "Warm up the rewrite engine.", mode: .myVoiceCasual, dictionary: [], snippets: [], language: "en"))
    for run in 1...runs {
        for item in cases {
            for mode in [WritingMode.myVoiceCasual, .myVoicePro, .prompt] {
                let rewriter = IncrementalRewriter(processor: processor, mode: mode, dictionary: [], snippets: [], language: item.language ?? "en")
                let fallbackCount = fallback.count
                let failureCount = client.failures
                let start = ContinuousClock.now
                let result = try await rewriter.rewrite(item.text)
                let elapsed = start.duration(to: .now)
                let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                try emitEvaluation([
                    "kind": "rewrite", "case": item.id, "run": run, "mode": mode.rawValue,
                    "raw": item.text, "language": item.language ?? "en", "output": result, "rewrite_seconds": seconds,
                    "variant": environment["ALOWD_BENCH_VARIANT"] ?? "candidate",
                    "fallback_chunks": fallback.count - fallbackCount,
                    "request_failures": client.failures - failureCount
                ])
            }
        }
    }
}

// The evaluation loop awaits every request serially; these counters are never
// accessed concurrently. The protocol is Sendable for the production queue.
private final class EvaluationFallback: PostProcessor, @unchecked Sendable {
    var count = 0

    func process(_ input: PostProcessingInput) async throws -> String {
        count += 1
        return try await RuleBasedPostProcessor().process(input)
    }
}

private final class EvaluationHTTPClient: OllamaHTTPClient, @unchecked Sendable {
    var failures = 0
    private let client = URLSessionOllamaHTTPClient()

    func preload(config: OllamaConfig) async throws {
        try await client.preload(config: config)
    }

    func generate(prompt: String, config: OllamaConfig) async throws -> String {
        do {
            return try await client.generate(prompt: prompt, config: config)
        } catch {
            failures += 1
            throw error
        }
    }
}
