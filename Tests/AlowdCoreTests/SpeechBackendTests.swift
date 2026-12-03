import Foundation
import Testing
@testable import AlowdCore

struct SpeechBackendTests {
    @Test func oldAndUnknownSettingsKeepWhisper() throws {
        for json in ["{}", #"{"speechBackend":"future_engine"}"#] {
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            #expect(settings.speechBackend == .whisper)
        }
    }

    @Test func backendChoiceRoundTrips() throws {
        var settings = AppSettings.default
        settings.speechBackend = .parakeetUltra
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
        #expect(decoded.effectiveSpeechBackend == (SpeechBackend.parakeetAvailable ? .parakeetUltra : .whisper))
    }

    @Test func incompatibleOptionsSelectWhisperWithAnExplanation() {
        var settings = AppSettings.default
        settings.speechBackend = .parakeetUltra
        settings.translateToEnglish = true
        #expect(settings.effectiveSpeechBackend == .whisper)
        #expect(settings.speechBackendFallbackReason != nil)
        settings.translateToEnglish = false
        settings.language = "ja"
        #expect(settings.effectiveSpeechBackend == .whisper)
        #expect(settings.speechBackendFallbackReason != nil)
        settings.language = "fr"
        #expect(settings.effectiveSpeechBackend == (SpeechBackend.parakeetAvailable ? .parakeetUltra : .whisper))
    }

    @Test func snapshotsReplaceEarlierGuessesWithoutDuplicatingThePrefix() {
        var state = StreamingTranscriptState()
        state.apply([TimedSegment(text: "Send thirteen invoices.", startSample: 0, endSample: 32_000)], decodedFrom: 0, through: 32_000, isFinal: false)
        #expect(state.confirmedText.isEmpty)
        #expect(state.confirmedEnd == 0)
        state.apply([TimedSegment(text: "Send thirty invoices. Thanks.", startSample: 0, endSample: 64_000)], decodedFrom: state.confirmedEnd, through: 64_000, isFinal: false)
        #expect(state.text == "Send thirty invoices. Thanks.")
        #expect(state.confirmedEnd == 0)
        state.apply([TimedSegment(text: "Send thirty invoices. Thanks again.", startSample: 0, endSample: 72_000)], decodedFrom: state.confirmedEnd, through: 72_000, isFinal: true)
        #expect(state.confirmedText == "Send thirty invoices. Thanks again.")
        #expect(state.pending.isEmpty)
    }
}
