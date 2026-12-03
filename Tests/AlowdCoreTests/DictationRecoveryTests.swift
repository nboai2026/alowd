import Foundation
import Testing
@testable import AlowdCore

@MainActor
private final class RecoveryDestination: DictationDestinationChecking {
    var current = true
    func capture() -> DictationDestination? { .init(processIdentifier: 42, appBundleIdentifier: "com.example.Editor") }
    func isCurrent(_ destination: DictationDestination) -> Bool { current && destination.processIdentifier == 42 }
}

private final class RecoveryProfile: ProfileReading, @unchecked Sendable {
    var settings = AppSettings.default
    func bootstrap() throws {}
    func loadSettings() throws -> AppSettings { settings }
    func loadDictionary() throws -> [DictionaryTerm] { [] }
    func loadSnippets() throws -> [Snippet] { [] }
}

private final class RecoveryRecorder: TemporaryAudioRecorder, @unchecked Sendable {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("recovery-\(UUID()).wav")
    var isRecording = false
    func beginTemporaryRecording() throws -> URL { isRecording = true; try Data().write(to: file); return file }
    func finishTemporaryRecording() throws -> URL { isRecording = false; return file }
    func discardTemporaryRecording() throws { isRecording = false; try? FileManager.default.removeItem(at: file) }
}

private final class RecoveryHistory: TranscriptHistoryWriting, @unchecked Sendable {
    struct DiskFailure: Error {}
    var fail = false
    var records: [TranscriptRecord] = []
    func append(_ record: TranscriptRecord) throws {
        if fail { throw DiskFailure() }
        records.append(record)
    }
}

private final class RecoveryInserter: TextInserter, @unchecked Sendable {
    var texts: [String] = []
    func insert(_ text: String) throws { texts.append(text) }
}

@MainActor
struct DictationRecoveryTests {
    private func makeRunner(profile: RecoveryProfile = .init(), destination: RecoveryDestination,
                            history: RecoveryHistory, inserter: RecoveryInserter) -> DictationSessionRunner {
        DictationSessionRunner(recorder: RecoveryRecorder(), profile: profile, history: history,
            pipelineFactory: { _ in
                DictationPipeline(engine: StubTranscriptionEngine(text: "um hello"), processor: RuleBasedPostProcessor(), inserter: inserter)
            }, destinationChecker: destination)
    }

    @Test func changedDestinationKeepsTheResultWithoutPasting() async throws {
        let destination = RecoveryDestination(), history = RecoveryHistory(), inserter = RecoveryInserter()
        let runner = makeRunner(destination: destination, history: history, inserter: inserter)
        _ = try runner.startRecording()
        destination.current = false
        await #expect(throws: TextInserterError.destinationChanged) { try await runner.stopDictation(selectedMode: nil) }
        #expect(inserter.texts.isEmpty)
        #expect(runner.lastCompletedResult?.finalText == "hello")
        #expect(history.records.first?.appBundleIdentifier == "com.example.Editor")
        #expect(runner.state == .idle)
    }

    @Test func resultSurvivesBothDestinationAndHistoryFailure() async throws {
        let destination = RecoveryDestination(), history = RecoveryHistory(), inserter = RecoveryInserter()
        history.fail = true
        let runner = makeRunner(destination: destination, history: history, inserter: inserter)
        _ = try runner.startRecording()
        destination.current = false
        await #expect(throws: TextInserterError.destinationChanged) { try await runner.stopDictation(selectedMode: nil) }
        #expect(runner.lastCompletedResult?.finalText == "hello")
        #expect(runner.lastHistoryError != nil)
        #expect(inserter.texts.isEmpty)
    }

    @Test func historyFailureDoesNotFalselyReportPasteFailure() async throws {
        let history = RecoveryHistory(), inserter = RecoveryInserter()
        history.fail = true
        let runner = makeRunner(destination: RecoveryDestination(), history: history, inserter: inserter)
        _ = try runner.startRecording()
        #expect(try await runner.stopDictation(selectedMode: nil) == "hello")
        #expect(inserter.texts == ["hello"])
        #expect(runner.lastHistoryError != nil)
        #expect(runner.lastCompletedResult?.finalText == "hello")
    }

    @Test func appProfileIsChosenAtStartAndDoesNotChangeMidRecording() async throws {
        let profile = RecoveryProfile(), history = RecoveryHistory(), inserter = RecoveryInserter()
        profile.settings.appWritingModes["com.example.Editor"] = .raw
        let runner = makeRunner(profile: profile, destination: RecoveryDestination(), history: history, inserter: inserter)
        _ = try runner.startRecording()
        profile.settings.appWritingModes["com.example.Editor"] = .myVoicePro
        #expect(try await runner.stopDictation(selectedMode: nil) == "um hello")
        #expect(history.records.first?.mode == .raw)
    }

    @Test func processingStagesDistinguishCleanupFromSpeech() async throws {
        let runner = makeRunner(destination: RecoveryDestination(), history: RecoveryHistory(), inserter: RecoveryInserter())
        var stages: [DictationSessionRunner.ProcessingStage] = []
        runner.onProcessingStageChanged = { stages.append($0) }
        _ = try runner.startRecording()
        _ = try await runner.stopDictation(selectedMode: nil)
        #expect(stages == [.finishingSpeech, .cleaningUp, .sendingPaste])
    }

    @Test func oldSettingsLoadWithoutAppProfiles() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.appWritingModes.isEmpty)
        var updated = settings
        updated.appWritingModes["com.example.Editor"] = .prompt
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(updated)) == updated)
    }
}
