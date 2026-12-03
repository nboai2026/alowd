import Foundation
import AVFoundation
import CryptoKit
import Darwin
import AlowdCore
import FluidAudio

private struct CorpusItem: Decodable {
    let id: String
    let language: String
    let file: String
    let reference: String
    let kind: String
    let sha256: String
}

private struct BenchError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func emit(_ value: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    print("COMPARE " + String(decoding: data, as: UTF8.self))
    fflush(stdout)
}

private func elapsed(_ start: ContinuousClock.Instant) -> Double {
    let duration = start.duration(to: .now).components
    return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
}

@main
private enum AlowdCompare {
    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data("Comparison failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func run() async throws {
        let arguments = Array(CommandLine.arguments.dropFirst())
        func option(_ name: String) -> String? {
            guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        guard let engine = option("--engine"), ["whisper", "parakeet-ultra"].contains(engine),
              let manifest = option("--manifest") else {
            throw BenchError(message: "Use --engine whisper|parakeet-ultra --manifest corpus.json [--runs 3] [--language en] [--download-model] [--model-cache PATH]")
        }
        let runs = max(1, Int(option("--runs") ?? "3") ?? 3)
        let forcedLanguage = option("--language")
        guard engine == "whisper" || forcedLanguage == nil else {
            throw BenchError(message: "--language configures Whisper only; Parakeet Ultra is evaluated with automatic language handling.")
        }
        let manifestURL = URL(fileURLWithPath: manifest).standardizedFileURL
        let allItems = try JSONDecoder().decode([CorpusItem].self, from: Data(contentsOf: manifestURL))
        let items = allItems.filter { forcedLanguage == nil || $0.language == forcedLanguage }
        guard !items.isEmpty else { throw BenchError(message: "The manifest has no matching cases.") }
        func audioURL(_ item: CorpusItem) -> URL {
            manifestURL.deletingLastPathComponent().appendingPathComponent(item.file).standardizedFileURL
        }
        for item in items {
            let digest = SHA256.hash(data: try Data(contentsOf: audioURL(item))).map { String(format: "%02x", $0) }.joined()
            guard digest == item.sha256 else { throw BenchError(message: "Audio changed since the corpus was frozen: \(item.id)") }
        }

        let setupStart = ContinuousClock.now
        let transcribe: @Sendable (URL) async throws -> String
        if engine == "whisper" {
            let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Alowd/models/whisperkit")
            let status = WhisperKitModelManager.status(in: root, variant: .largeV3Turbo)
            guard let folder = status.modelFolder else { throw BenchError(message: status.message) }
            let recognizer = try await WhisperKitTranscriptionEngine(modelPath: folder, modelRoot: root, language: forcedLanguage)
            transcribe = { try await recognizer.transcribe(audioFile: $0).text }
        } else {
            let cache = URL(fileURLWithPath: option("--model-cache") ?? ".build/engine-models", isDirectory: true).standardizedFileURL
            let modelDirectory = cache.appendingPathComponent("parakeet-ultra-coreml", isDirectory: true)
            let models: AsrModels
            if arguments.contains("--download-model") {
                models = try await AsrModels.downloadAndLoad(to: modelDirectory, version: .ultra)
            } else {
                guard AsrModels.modelsExist(at: modelDirectory, version: .ultra) else {
                    throw BenchError(message: "Parakeet Ultra is not cached. Use --download-model once to install it.")
                }
                models = try await AsrModels.load(from: modelDirectory, version: .ultra)
            }
            let recognizer = AsrManager()
            try await recognizer.loadModels(models)
            transcribe = { url in
                let samples = try AudioConverter().resampleAudioFile(url)
                // Never carry decoder state between unrelated clips or runs.
                var state = try TdtDecoderState()
                return try await recognizer.transcribe(samples, decoderState: &state).text
            }
        }
        try emit([
            "kind": "setup", "engine": engine, "setup_seconds": elapsed(setupStart),
            "language_policy": forcedLanguage ?? "auto", "download_allowed": arguments.contains("--download-model"),
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "physical_memory_bytes": ProcessInfo.processInfo.physicalMemory,
            "processor_count": ProcessInfo.processInfo.processorCount,
            "measurement": "batch file-to-text; no cleanup, live replay, paste, or history"
        ])

        // Same warm-up clip in each independent process; setup is never mixed
        // into a warm decode measurement.
        _ = try await transcribe(audioURL(items.first { !$0.reference.isEmpty } ?? items[0]))
        for run in 1...runs {
            for item in items {
                let url = audioURL(item)
                let file = try AVAudioFile(forReading: url)
                let audioSeconds = Double(file.length) / file.fileFormat.sampleRate
                let start = ContinuousClock.now
                let output = try await transcribe(url)
                let seconds = elapsed(start)
                var usage = rusage()
                getrusage(RUSAGE_SELF, &usage)
                try emit([
                    "kind": "decode", "engine": engine, "case": item.id, "language": item.language,
                    "language_policy": forcedLanguage ?? "auto", "source_kind": item.kind,
                    "audio_sha256": item.sha256, "run": run, "audio_seconds": audioSeconds,
                    "decode_seconds": seconds, "reference": item.reference, "output": output,
                    "peak_rss_bytes": usage.ru_maxrss
                ])
            }
        }
    }
}
