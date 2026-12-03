import Foundation

/// Splits a transcript into the pieces the rewrite model sees one at a time.
///
/// Ordinary sentence boundaries stay stable. A later self-correction can join
/// its predecessor again, so the model sees both values and decides what was
/// superseded. IncrementalRewriter invalidates the old memo in that case.
public enum RewriteChunker {
    /// Sentences shorter than this are merged into the next one, so "Okay."
    /// never reaches the model on its own. Handed a bare interjection, a chat
    /// model tends to reply to it rather than rewrite it.
    public static let minimumChunkLength = 60
    /// A run this long with no sentence end closes at the next comma or
    /// semicolon, so one unpunctuated ramble can't become a last chunk that
    /// takes several seconds to rewrite after stop.
    public static let maximumChunkLength = 240

    /// Round-1 chains raised long-clip rewrite-after-stop from 0.98 s to
    /// 3.07 s. Allow one ordinary 240-character chunk plus a 120-character
    /// repair, rather than letting repairs grow to the 2,400-character guard.
    public static let maximumLinkedChunkLength = 360

    public static func chunks(_ text: String) -> [String] {
        var chunks: [String] = []
        var current = ""
        for sentence in sentences(text) {
            if current.isEmpty, let previous = chunks.last,
               linksCorrection(previous: previous, next: sentence),
               previous.count + 1 + sentence.count <= maximumLinkedChunkLength {
                current = chunks.removeLast()
            }
            current = current.isEmpty ? sentence : current + " " + sentence
            if current.count >= minimumChunkLength, sentence.last.map({ ".!?…,;".contains($0) }) ?? false {
                chunks.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    /// Complete chunks available for prefetch. A subsequent correction may
    /// supersede one; consumers must invalidate chunks missing from an update.
    public static func closedChunks(_ text: String) -> [String] {
        Array(chunks(text).dropLast())
    }

    /// This only supplies context; it never deletes words. In particular,
    /// "actually" can introduce a new point or correct someone else, so the
    /// model still has to apply the conservative uncertainty rule.
    /// In ten synthetic runs per mode, prompt-only cleanup kept Thursday when
    /// the correction to Wednesday arrived in the next chunk. The repair must
    /// see the original sentence, even if that sentence was already rewritten.
    static func linksCorrection(previous: String, next: String) -> Bool {
        if CorrectionCues.opensRepair(next) { return true }
        // Only the immediately preceding sentence may license a restatement.
        // Searching an earlier merged repair chained unrelated later thoughts.
        guard let last = sentences(previous).last else { return false }
        let restatement = #"^(maybe\b|i think\b|it['’]s\b|it is\b|we should\b|let['’]s\b|peut-être\b|je pense\b|on devrait\b|c['’]est\b)"#
        return CorrectionCues.containsRepair(last)
            && next.lowercased().range(of: restatement, options: .regularExpression) != nil
    }

    /// Words up to and including one ending in terminal punctuation. Whisper
    /// punctuates its output, so this is where the speaker's sentences end.
    /// Past `maximumChunkLength` a comma or semicolon ends one too. Sentence
    /// detection stays prefix-stable; correction linking happens above it.
    static func sentences(_ text: String, splittingLongSentences: Bool = true) -> [String] {
        var sentences: [String] = []
        var current = ""
        for word in text.split(whereSeparator: \.isWhitespace) {
            current = current.isEmpty ? String(word) : current + " " + word
            guard let last = word.last else { continue }
            if ".!?…".contains(last) || (splittingLongSentences && ",;".contains(last) && current.count >= maximumChunkLength) {
                sentences.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            sentences.append(current)
        }
        return sentences
    }
}

/// Rewrites a transcript chunk by chunk, starting while the user is still
/// talking.
///
/// A whole-transcript rewrite cannot start until the user stops, and its cost
/// grows with every word: ~27 ms per output token on qwen3.6:35b, so a
/// 1,300-character dictation spent 7.8 s in the rewrite alone. Rewriting each
/// sentence as soon as it is final leaves only the last one for after stop.
///
/// Requests run one at a time, in the order they were asked for. Ollama
/// answers one at a time anyway, and queueing here is what lets a stale
/// speculative request be cancelled before it reaches the model.
public actor IncrementalRewriter {
    private let processor: PostProcessor
    private let mode: WritingMode
    private let dictionary: [DictionaryTerm]
    private let snippets: [Snippet]
    private let language: String?
    private var rewrites: [String: Task<String, Error>] = [:]
    private var completed: [String: String] = [:]
    public private(set) var fallbackChunkCount = 0
    private var queueTail: Task<Void, Never>?
    /// Set once the final rewrite starts. From then on a prefetch still in
    /// flight from recording must not cancel anything: the final rewrite may
    /// be awaiting exactly the chunk it would cancel.
    private var isFinishing = false
    private var isCancelled = false

    public init(
        processor: PostProcessor,
        mode: WritingMode,
        dictionary: [DictionaryTerm],
        snippets: [Snippet],
        language: String?
    ) {
        self.processor = processor
        self.mode = mode
        self.dictionary = dictionary
        self.snippets = snippets
        self.language = language
    }

    /// Starts rewriting whichever of `chunks` has not been started yet.
    ///
    /// Every update supplies the complete wanted set. The speculative flag
    /// remains source-compatible with callers, but closed chunks can now also
    /// reopen, so both kinds of stale request must be invalidated identically.
    public func prefetch(_ chunks: [String], speculative _: Bool = false) {
        guard !isFinishing, !isCancelled, mode != .raw else { return }
        let wanted = Set(chunks)
        // A correction can reopen even a non-speculative chunk. Cancel its
        // stale request immediately rather than leave it ahead of the repair
        // in Ollama's serial queue until stop.
        for chunk in rewrites.keys where !wanted.contains(chunk) {
            rewrites.removeValue(forKey: chunk)?.cancel()
        }
        for chunk in chunks where rewrites[chunk] == nil {
            enqueue(chunk)
        }
    }

    /// The rewrite of the whole `text`: reuses every chunk already rewritten
    /// or in progress and requests only the rest.
    public func rewrite(_ text: String, maximumWait: Duration = .seconds(2)) async throws -> String {
        guard !isCancelled else { throw CancellationError() }
        guard mode != .raw else { return text }
        defer { if Task.isCancelled { cancel() } }
        let deadline = ContinuousClock.now.advanced(by: maximumWait)
        fallbackChunkCount = 0
        let chunks = RewriteChunker.chunks(text)
        // Speculation on text that did not survive (the speaker paused, then
        // carried on) must not hold up the chunks that are actually needed.
        let wanted = Set(chunks)
        for (chunk, task) in rewrites where !wanted.contains(chunk) {
            task.cancel()
            rewrites[chunk] = nil
        }
        prefetch(chunks)
        isFinishing = true
        var parts: [String] = []
        for chunk in chunks {
            try Task.checkCancellation()
            guard !isCancelled else { throw CancellationError() }
            if let ready = completed[chunk] {
                parts.append(ready)
                continue
            }
            guard let task = rewrites[chunk] else { continue }
            do {
                if let rewritten = try await Self.value(of: task, before: deadline) {
                    parts.append(rewritten)
                } else {
                    parts.append(try await fallback(for: chunk))
                }
            } catch where !Task.isCancelled {
                guard !isCancelled else { throw CancellationError() }
                // The chunk's own request was cancelled or failed; the
                // dictation itself was not, and must not be lost for it.
                // Retried through the queue, which keeps requests one at a time.
                if ContinuousClock.now < deadline {
                    rewrites[chunk] = nil
                    enqueue(chunk)
                    if let retry = rewrites[chunk], let rewritten = try await Self.value(of: retry, before: deadline) {
                        parts.append(rewritten)
                        continue
                    }
                }
                parts.append(try await fallback(for: chunk))
            }
        }
        try Task.checkCancellation()
        return parts.joined(separator: " ")
    }

    public func cancel() {
        isCancelled = true
        for task in rewrites.values { task.cancel() }
        queueTail?.cancel()
        rewrites.removeAll()
        completed.removeAll()
    }

    private func fallback(for chunk: String) async throws -> String {
        fallbackChunkCount += 1
        return try await RuleBasedPostProcessor().process(input(for: chunk))
    }

    /// AsyncStream lets the deadline release the caller even if a third-party
    /// processor does not cooperate with cancellation. A task group would wait
    /// for that processor before leaving its scope and defeat the deadline.
    private static func value(of task: Task<String, Error>, before deadline: ContinuousClock.Instant) async throws -> String? {
        guard ContinuousClock.now < deadline else {
            task.cancel()
            try Task.checkCancellation()
            return nil
        }
        let (stream, continuation) = AsyncStream<Result<String, Error>>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let waiter = Task {
            do { continuation.yield(.success(try await task.value)) }
            catch { continuation.yield(.failure(error)) }
            continuation.finish()
        }
        let timer = Task {
            do { try await ContinuousClock().sleep(until: deadline) }
            catch { return }
            continuation.finish()
        }
        defer {
            waiter.cancel()
            timer.cancel()
            continuation.finish()
        }
        var iterator = stream.makeAsyncIterator()
        guard let result = await iterator.next() else {
            task.cancel()
            try Task.checkCancellation()
            return nil
        }
        return try result.get()
    }

    private func input(for chunk: String) -> PostProcessingInput {
        PostProcessingInput(rawText: chunk, mode: mode, dictionary: dictionary, snippets: snippets, language: language)
    }

    private func enqueue(_ chunk: String) {
        let previous = queueTail
        let processor = self.processor
        let input = input(for: chunk)
        let task = Task { () throws -> String in
            await previous?.value
            try Task.checkCancellation()
            let result = try await processor.process(input)
            try Task.checkCancellation()
            completed[chunk] = result
            return result
        }
        rewrites[chunk] = task
        queueTail = Task { _ = try? await task.value }
    }
}
