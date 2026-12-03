import Foundation
import Testing
@testable import AlowdCore

struct RewriteChunkerTests {
    @Test func splitsAtSentenceEnds() {
        let text = "This first sentence is comfortably long enough to stand alone. And the second one is long enough to stand on its own too."
        #expect(RewriteChunker.chunks(text) == [
            "This first sentence is comfortably long enough to stand alone.",
            "And the second one is long enough to stand on its own too.",
        ])
    }

    @Test func shortSentencesNeverReachTheModelAlone() {
        // A chat model handed a bare "Okay." tends to reply to it.
        let chunks = RewriteChunker.chunks("Okay. Yeah. So the deploy went out on Tuesday and nobody noticed anything wrong.")
        #expect(chunks == ["Okay. Yeah. So the deploy went out on Tuesday and nobody noticed anything wrong."])
    }

    @Test func ordinaryClosedChunksStayStableAsMoreSpeechArrives() {
        // Ordinary speech still reuses its chunks. Only a subsequent correction
        // may reopen a chunk, covered by the invalidation tests below.
        let final = "Um so the first thing I wanted to say is that the build is green again. "
            + "The second thing is that we should ship on Thursday. Right. "
            + "And then the last thing is the docs, which still mention the old flag, and that needs a fix. "
            + String(repeating: "and then we kept going without ever stopping the sentence, ", count: 8)
            + "until the end."
        let words = final.split(separator: " ")
        let finalChunks = RewriteChunker.chunks(final)
        for length in 1...words.count {
            let prefix = words.prefix(length).joined(separator: " ")
            let closed = RewriteChunker.closedChunks(prefix)
            #expect(Array(finalChunks.prefix(closed.count)) == closed, "Prefix of \(length) words changed a closed chunk")
        }
    }

    @Test func anUnpunctuatedRambleClosesAtACommaOnceItIsLong() {
        // Otherwise the whole ramble is one open chunk, rewritten after stop.
        let ramble = String(repeating: "and then we kept going without ever stopping the sentence, ", count: 10)
        let chunks = RewriteChunker.chunks(ramble)
        #expect(chunks.count > 1)
        #expect(chunks.dropLast().allSatisfy { $0.count <= RewriteChunker.maximumChunkLength + 80 })
    }

    @Test func emptyTextHasNoChunks() {
        #expect(RewriteChunker.chunks("   ").isEmpty)
    }

    @Test func correctionsSeeTheSupersededSentence() {
        let first = "The meeting with the design team should be on Thursday at three."
        for repair in ["Actually, Wednesday at seven.", "Sorry, Wednesday at seven.",
                       "No, I mean Wednesday at seven.", "Wait, Wednesday at seven.",
                       "Make that Wednesday at seven.", "It's actually Wednesday at seven."] {
            #expect(RewriteChunker.chunks("\(first) \(repair)") == ["\(first) \(repair)"])
        }
    }

    @Test func vacillationAndItsFinalHedgeStayTogether() {
        let text = "Sometimes I repeat myself while deciding what to do, and I would say maybe, no, I don't think, no, maybe yes. Maybe we should agree."
        #expect(RewriteChunker.chunks(text) == [text])
    }

    @Test func aCorrectionChainNeverMergesPastTheLinkedChunkCap() {
        let text = String(repeating: "Actually, the meeting with the design team is on Wednesday at seven. ", count: 80)
        let chunks = RewriteChunker.chunks(text)
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.count <= RewriteChunker.maximumLinkedChunkLength })
    }

    @Test func anEarlyRepairDoesNotChainThroughALongDictation() {
        let start = "We planned to use the eastern laboratory for the entire afternoon. Sorry, the western laboratory is available instead."
        let later = (0..<27).map { index in
            ["I think the inspection notes for sample \(index) belong in the shared archive.",
             "Let's review the inventory for batch \(index) before the courier arrives.",
             "Maybe the technicians can photograph specimen \(index) beside the measuring scale."][index % 3]
        }.joined(separator: " ")
        let text = start + " " + later
        #expect(text.count >= 2_000)
        let chunks = RewriteChunker.chunks(text)
        #expect(chunks.allSatisfy { $0.count <= RewriteChunker.maximumLinkedChunkLength })
        // Main only merges sentences up to its 60-character minimum. Each
        // later sentence here exceeds that minimum, so its final chunk is last.
        #expect(chunks.last == RewriteChunker.sentences(text).last)
        #expect(!RewriteChunker.linksCorrection(previous: chunks[0], next: "I think this is another independent point."))
        let finalRepair = " Pardon, use the other measuring scale for the photograph."
        #expect(RewriteChunker.chunks(text + finalRepair).last == later.components(separatedBy: ". ").last! + finalRepair)
    }

    @Test func linksFrenchAndMixedLanguageRepairsButNotDiscourseFillers() {
        let previous = "Le rendez-vous avec les chercheurs du laboratoire aura lieu lundi."
        for marker in ["Non", "Pardon", "Je veux dire", "Enfin non", "Plutôt", "Ou plutôt", "Attends", "En fait non"] {
            let repair = "\(marker), mardi matin."
            #expect(RewriteChunker.chunks(previous + " " + repair) == [previous + " " + repair])
            #expect(CorrectionCues.containsRepair("La date est lundi, \(marker.lowercased()), mardi."))
        }
        for filler in ["En fait", "Enfin"] {
            let next = "\(filler), les participants recevront aussi un compte rendu détaillé."
            #expect(RewriteChunker.chunks(previous + " " + next) == [previous, next])
            #expect(!CorrectionCues.containsRepair(next))
        }
        #expect(RewriteChunker.linksCorrection(previous: previous, next: "Sorry, Tuesday morning."))
        #expect(RewriteChunker.linksCorrection(previous: "The workshop is Monday, pardon, mardi. On doit encore confirmer la salle.", next: "I think the team needs lunch." ) == false)
        #expect(RewriteChunker.linksCorrection(previous: "Pour le lieu je dirais non, enfin non, plutôt ailleurs.", next: "Peut-être au jardin."))
    }

    @Test func uncertaintyAndNegationAreNeverDeletedByTheChunker() {
        for text in ["I don't know if we can record a video, but maybe audio first.",
                     "I don't know how difficult it is.", "It's not Thursday, it's Wednesday."] {
            #expect(RewriteChunker.chunks(text).joined(separator: " ") == text)
        }
    }
}

struct IncrementalRewriterTests {
    @Test func deadlineDoesNotWaitForAnUncooperativeProcessor() async throws {
        let processor = UncooperativeRewriteProcessor()
        defer { processor.release() }
        let rewriter = IncrementalRewriter(processor: processor, mode: .myVoiceCasual, dictionary: [], snippets: [], language: "en")
        let text = "Keep every word in this sentence."
        let result = try await rewriter.rewrite(text, maximumWait: .milliseconds(30))
        #expect(result == text)
        #expect(!processor.completed)
    }

    @Test func slowRewriteHasOneBudgetForAllRemainingChunks() async throws {
        let processor = UncooperativeRewriteProcessor()
        defer { processor.release() }
        let rewriter = IncrementalRewriter(processor: processor, mode: .myVoiceCasual, dictionary: [], snippets: [], language: "en")
        let text = "This first sentence is comfortably long enough to stand alone. And the second sentence also needs to be preserved in the result."
        let result = try await rewriter.rewrite(text, maximumWait: .milliseconds(30))
        // Assert the deadline outcome, not scheduler speed on a busy runner.
        #expect(result == text)
        #expect(await rewriter.fallbackChunkCount == 2)
    }

    @Test func aCompletedPrefetchSurvivesAnExpiredDeadline() async throws {
        let processor = RecordingProcessor()
        let rewriter = IncrementalRewriter(processor: processor, mode: .myVoiceCasual, dictionary: [], snippets: [], language: "en")
        let text = "This first sentence is comfortably long enough to stand alone."
        await rewriter.prefetch([text])
        // Join the actor after the immediate processor has been scheduled.
        for _ in 0..<100 where processor.completed.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
        try await Task.sleep(for: .milliseconds(2))
        #expect(try await rewriter.rewrite(text, maximumWait: .zero) == "[\(text)]")
        #expect(await rewriter.fallbackChunkCount == 0)
    }

    private let first = "This first sentence is comfortably long enough to stand alone."
    private let second = "And the second one is long enough to stand on its own too."

    private func makeRewriter(_ processor: RecordingProcessor) -> IncrementalRewriter {
        IncrementalRewriter(processor: processor, mode: .myVoiceCasual, dictionary: [], snippets: [], language: "en")
    }

    @Test func rewritesEachChunkAndJoinsThemInOrder() async throws {
        let processor = RecordingProcessor()
        let result = try await makeRewriter(processor).rewrite("\(first) \(second)")
        #expect(result == "[\(first)] [\(second)]")
    }

    @Test func prefetchedChunksAreNotRewrittenAgain() async throws {
        let processor = RecordingProcessor()
        let rewriter = makeRewriter(processor)
        await rewriter.prefetch([first])
        _ = try await rewriter.rewrite("\(first) \(second)")
        #expect(processor.inputs == [first, second], "Stop must only pay for the chunk it has not seen")
    }

    @Test func requestsRunOneAtATimeInOrder() async throws {
        let processor = RecordingProcessor(delay: 0.02)
        let rewriter = makeRewriter(processor)
        await rewriter.prefetch([first, second])
        _ = try await rewriter.rewrite("\(first) \(second)")
        #expect(processor.maximumConcurrency == 1)
        #expect(processor.inputs == [first, second])
    }

    @Test func speculationOnTextThatDidNotSurviveIsCancelled() async throws {
        // The speaker paused mid-thought (the open chunk was rewritten on
        // spec), then carried on: that chunk no longer exists.
        let processor = RecordingProcessor(delay: 0.2)
        let rewriter = makeRewriter(processor)
        let abandoned = "And the second one is long enough"
        await rewriter.prefetch([first, abandoned])
        let result = try await rewriter.rewrite("\(first) \(second)")
        #expect(result == "[\(first)] [\(second)]")
        #expect(!processor.completed.contains(abandoned), "Stale speculation must not run to completion ahead of real work")
    }

    @Test func aWrongGuessStopsHoldingUpTheQueueAsSoonAsItIsSuperseded() async throws {
        // Paused, so the unfinished chunk was rewritten on spec; then the
        // speaker carried on and the chunk grew. The guess must go at once,
        // not linger in the serial queue until stop.
        let processor = RecordingProcessor(delay: 0.2)
        let rewriter = makeRewriter(processor)
        let guess = "And the second one is long enough"
        await rewriter.prefetch([first])
        await rewriter.prefetch([first, guess], speculative: true)
        await rewriter.prefetch([first])
        try await Task.sleep(nanoseconds: 600_000_000)
        #expect(!processor.completed.contains(guess))
    }

    /// Regression: a prefetch scheduled during recording can reach the actor
    /// after the final rewrite has started. It used to cancel the chunk the
    /// rewrite was awaiting, which threw CancellationError, and the whole
    /// dictation was discarded as "cancelled".
    @Test func aLatePrefetchCannotCancelWhatTheFinalRewriteNeeds() async throws {
        let processor = RecordingProcessor(delay: 0.1)
        let rewriter = makeRewriter(processor)
        await rewriter.prefetch([first, second], speculative: true)
        async let result = rewriter.rewrite("\(first) \(second)")
        try await Task.sleep(nanoseconds: 20_000_000)
        await rewriter.prefetch([first])
        #expect(try await result == "[\(first)] [\(second)]")
    }

    @Test func aChunkWhoseRequestFailedIsRetriedNotLost() async throws {
        let processor = FlakyProcessor(failures: 1)
        let rewriter = IncrementalRewriter(processor: processor, mode: .myVoiceCasual, dictionary: [], snippets: [], language: nil)
        #expect(try await rewriter.rewrite(first) == "ok")
    }

    @Test func aRetryWaitsItsTurnInTheQueue() async throws {
        // Codex review: retrying outside the queue ran two requests at once.
        let processor = FlakyProcessor(failures: 1, delay: 0.05)
        let rewriter = IncrementalRewriter(processor: processor, mode: .myVoiceCasual, dictionary: [], snippets: [], language: nil)
        _ = try await rewriter.rewrite("\(first) \(second)")
        #expect(processor.maximumConcurrency == 1)
    }

    @Test func carriesModeAndLanguageToEveryChunk() async throws {
        let processor = RecordingProcessor()
        let rewriter = IncrementalRewriter(processor: processor, mode: .myVoicePro, dictionary: [], snippets: [], language: "fr")
        _ = try await rewriter.rewrite(first)
        #expect(processor.modes == [.myVoicePro])
        #expect(processor.languages == ["fr"])
    }

    @Test func correctionInvalidatesAPreviouslyClosedMemo() async throws {
        let previous = "The meeting with the design team should be on Thursday at three."
        let corrected = previous + " Actually, make that Wednesday at seven."
        let processor = RecordingProcessor()
        let rewriter = makeRewriter(processor)
        await rewriter.prefetch([previous])
        try await Task.sleep(for: .milliseconds(20))
        let result = try await rewriter.rewrite(corrected)
        #expect(result == "[\(corrected)]", "The old value must not survive as a separate memo")
        #expect(processor.inputs == [previous, corrected])
    }

    @Test func aReopenedNonSpeculativeChunkIsCancelledDuringRecording() async throws {
        let previous = "The meeting with the design team should be on Thursday at three."
        let corrected = previous + " Actually, make that Wednesday at seven."
        let following = "Please send the final agenda to Pierre before the end of the day."
        let processor = RecordingProcessor(delay: 0.15)
        let rewriter = makeRewriter(processor)
        await rewriter.prefetch([previous])
        try await Task.sleep(for: .milliseconds(20))
        await rewriter.prefetch(RewriteChunker.closedChunks("\(corrected) \(following)"))
        let result = try await rewriter.rewrite("\(corrected) \(following)")
        #expect(!processor.completed.contains(previous))
        #expect(result == "[\(corrected)] [\(following)]")
        #expect(processor.maximumConcurrency == 1)
    }

    @Test func rawModeKeepsExactWhitespaceAndNeverPrefetches() async throws {
        let processor = RecordingProcessor()
        let rewriter = IncrementalRewriter(processor: processor, mode: .raw, dictionary: [], snippets: [], language: nil)
        let text = "Send it to Paul.  Sorry, to Pierre.\n"
        await rewriter.prefetch([text])
        #expect(try await rewriter.rewrite(text) == text)
        #expect(processor.inputs.isEmpty)
    }
}

/// Wraps each chunk in brackets so joins are visible, and records what it saw.
private final class UncooperativeRewriteProcessor: PostProcessor, @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var continuation: CheckedContinuation<String, Never>?
    var completed: Bool { lock.withLock { finished } }
    func process(_ input: PostProcessingInput) async throws -> String {
        await withCheckedContinuation { continuation in
            let alreadyReleased = lock.withLock {
                if finished { return true }
                self.continuation = continuation
                return false
            }
            if alreadyReleased { continuation.resume(returning: "late rewrite") }
        }
    }

    func release() {
        let pending = lock.withLock {
            finished = true
            let pending = continuation
            continuation = nil
            return pending
        }
        pending?.resume(returning: "late rewrite")
    }
}

final class RecordingProcessor: PostProcessor, @unchecked Sendable {
    private let lock = NSLock()
    private let delay: TimeInterval
    private var active = 0
    private(set) var maximumConcurrency = 0
    private var _inputs: [String] = []
    private var _completed: [String] = []
    private var _modes: [WritingMode] = []
    private var _languages: [String?] = []

    init(delay: TimeInterval = 0) {
        self.delay = delay
    }

    var activeCount: Int { lock.withLock { active } }
    var inputs: [String] { lock.withLock { _inputs } }
    var completed: [String] { lock.withLock { _completed } }
    var modes: [WritingMode] { lock.withLock { _modes } }
    var languages: [String?] { lock.withLock { _languages } }

    func process(_ input: PostProcessingInput) async throws -> String {
        lock.withLock {
            _inputs.append(input.rawText)
            _modes.append(input.mode)
            _languages.append(input.language)
            active += 1
            maximumConcurrency = max(maximumConcurrency, active)
        }
        defer { lock.withLock { active -= 1 } }
        if delay > 0 {
            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        lock.withLock { _completed.append(input.rawText) }
        return "[\(input.rawText)]"
    }
}

final class FlakyProcessor: PostProcessor, @unchecked Sendable {
    private let lock = NSLock()
    private var failures: Int
    private let delay: TimeInterval
    private var active = 0
    private(set) var maximumConcurrency = 0

    init(failures: Int, delay: TimeInterval = 0) {
        self.failures = failures
        self.delay = delay
    }

    func process(_ input: PostProcessingInput) async throws -> String {
        let fail = lock.withLock { () -> Bool in
            active += 1
            maximumConcurrency = max(maximumConcurrency, active)
            guard failures > 0 else { return false }
            failures -= 1
            return true
        }
        defer { lock.withLock { active -= 1 } }
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        if fail { throw CancellationError() }
        return "ok"
    }
}
