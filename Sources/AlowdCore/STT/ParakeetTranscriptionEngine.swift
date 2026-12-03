#if canImport(FluidAudio)
import Foundation
import FluidAudio

/// Snapshot decoding: every intermediate result remains provisional. A final
/// pass covers the whole recording, including long audio handled by the SDK.
public final class ParakeetTranscriptionEngine: TranscriptionEngine, LiveSampleTranscribing, Sendable {
    public var usesWholeRecordingSnapshots: Bool { true }
    private let manager: AsrManager
    private let gate = DecodeGate()

    public init(modelDirectory: URL) async throws {
        // Local-only loading: recording must never initiate a model download.
        let models = try AsrModels.loadLocal(from: modelDirectory, version: .ultra)
        let manager = AsrManager()
        try await manager.loadModels(models)
        self.manager = manager
    }

    public func transcribe(audioFile: URL) async throws -> TranscriptResult {
        try Task.checkCancellation()
        let samples = try AudioConverter().resampleAudioFile(audioFile)
        let result = try await transcribeSegments(samples, languageHint: nil, shouldContinue: { !Task.isCancelled })
        return TranscriptResult(text: result.segments.map(\.text).joined(separator: " "))
    }

    public func transcribeSegments(_ samples: [Float], languageHint: String?,
        shouldContinue: @escaping @Sendable () -> Bool) async throws -> SegmentedTranscript {
        try await gate.run { [manager] in
            try Task.checkCancellation()
            guard shouldContinue() else { throw CancellationError() }
            guard !samples.isEmpty else { return SegmentedTranscript(segments: []) }
            // No mutable decoder state survives a snapshot or recording.
            var state = try TdtDecoderState()
            let result = try await manager.transcribe(samples, decoderState: &state)
            try Task.checkCancellation()
            guard shouldContinue() else { throw CancellationError() }
            // A single segment keeps confirmedEnd at zero until the final pass.
            // Do not publish a configured language as a detected language.
            return SegmentedTranscript(segments: [TimedSegment(text: result.text, startSample: 0, endSample: samples.count)])
        }
    }
}
#endif
