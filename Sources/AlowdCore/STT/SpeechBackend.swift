import Foundation
#if canImport(FluidAudio)
import FluidAudio
#endif

public enum SpeechBackend: String, Codable, CaseIterable, Sendable {
    case whisper
    case parakeetUltra = "parakeet_ultra"

    public var displayName: String {
        self == .whisper ? "Whisper" : "Parakeet Ultra"
    }

    public static var parakeetAvailable: Bool {
        #if canImport(FluidAudio) && arch(arm64)
        true
        #else
        false
        #endif
    }

    public static let parakeetLanguages: Set<String> = [
        "bg", "hr", "cs", "da", "nl", "en", "et", "fi", "fr", "de", "el", "hu", "it",
        "lv", "lt", "mt", "pl", "pt", "ro", "ru", "sk", "sl", "es", "sv", "uk"
    ]
}

public extension AppSettings {
    var speechBackendFallbackReason: String? {
        guard speechBackend == .parakeetUltra else { return nil }
        guard SpeechBackend.parakeetAvailable else {
            return "Parakeet requires an Apple silicon build with Swift 6.2 or newer. Using Whisper."
        }
        if translateToEnglish { return "Translation uses Whisper. Parakeet transcribes speech as spoken." }
        if let language, !SpeechBackend.parakeetLanguages.contains(language) {
            return "This language uses Whisper. Parakeet supports 25 European languages."
        }
        return nil
    }

    var effectiveSpeechBackend: SpeechBackend {
        speechBackendFallbackReason == nil ? speechBackend : .whisper
    }
}

public struct SpeechModelStatus: Sendable {
    public let isReady: Bool
    public let message: String
}

/// One source of truth for settings, readiness, prewarming and file/live decoding.
public enum SpeechEngineFactory {
    public static func parakeetDirectory(profileRoot: URL) -> URL {
        #if canImport(FluidAudio)
        let folder = Repo.parakeetUltra.folderName
        #else
        let folder = "parakeet-ultra"
        #endif
        return profileRoot.appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(folder, isDirectory: true)
    }

    public static func status(settings: AppSettings) -> SpeechModelStatus {
        if settings.effectiveSpeechBackend == .parakeetUltra {
            #if canImport(FluidAudio)
            let ready = AsrModels.modelsExist(at: parakeetDirectory(profileRoot: settings.profileDirectory), version: .ultra)
            return SpeechModelStatus(isReady: ready, message: ready ? "Parakeet Ultra installed." : "Install Parakeet Ultra in Settings (about 615 MB).")
            #endif
        }
        let status = WhisperKitModelManager.status(
            in: AlowdPaths.whisperKitModelRoot(profileRoot: settings.profileDirectory),
            variant: WhisperKitModelVariant.named(settings.modelVariant))
        return SpeechModelStatus(isReady: status.isReady, message: status.message)
    }

    public static func installParakeet(profileRoot: URL) async throws {
        #if canImport(FluidAudio)
        guard SpeechBackend.parakeetAvailable else { throw SpeechEngineError.unavailable }
        _ = try await AsrModels.download(to: parakeetDirectory(profileRoot: profileRoot), version: .ultra)
        #else
        throw SpeechEngineError.unavailable
        #endif
    }

    public static func make(settings: AppSettings) async throws -> any TranscriptionEngine & LiveSampleTranscribing {
        try Task.checkCancellation()
        if settings.effectiveSpeechBackend == .parakeetUltra {
            #if canImport(FluidAudio)
            return try await ParakeetTranscriptionEngine(modelDirectory: parakeetDirectory(profileRoot: settings.profileDirectory))
            #endif
        }
        let root = AlowdPaths.whisperKitModelRoot(profileRoot: settings.profileDirectory)
        let status = WhisperKitModelManager.status(in: root, variant: WhisperKitModelVariant.named(settings.modelVariant))
        guard let folder = status.modelFolder else { throw SpeechEngineError.missing(status.message) }
        return try await WhisperKitTranscriptionEngine(modelPath: folder, modelRoot: root,
            language: settings.language, translateToEnglish: settings.translateToEnglish)
    }
}

private enum SpeechEngineError: LocalizedError {
    case unavailable, missing(String)
    var errorDescription: String? {
        switch self {
        case .unavailable: "Parakeet Ultra is unavailable in this build."
        case .missing(let message): "\(message) Install the model in Settings."
        }
    }
}
