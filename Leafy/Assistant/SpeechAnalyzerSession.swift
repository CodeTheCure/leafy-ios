import AVFoundation
import Foundation
import Speech

/// iOS 26 on-device transcription with `SpeechAnalyzer` + `SpeechTranscriber`. Installs the speech
/// model for the person's language through `AssetInventory` the first time.
@available(iOS 26.0, *)
final class SpeechAnalyzerSession: @unchecked Sendable {
    enum SetupError: Error {
        case unsupportedLocale
        case noAudioFormat
    }

    private let analyzer: SpeechAnalyzer
    private let transcriber: SpeechTranscriber
    private let converter: SpeechBufferConverter
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let inputs: AsyncStream<AnalyzerInput>
    private var resultsTask: Task<Void, Never>?

    private init(analyzer: SpeechAnalyzer, transcriber: SpeechTranscriber, format: AVAudioFormat) {
        self.analyzer = analyzer
        self.transcriber = transcriber
        converter = SpeechBufferConverter(target: format)
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(256))
        inputs = stream
        self.continuation = continuation
    }

    /// Whether the new analyzer can run here at all (not on every device or simulator).
    static var isSupported: Bool { SpeechTranscriber.isAvailable }

    /// Builds a session for `locale`, downloading the model if needed (`onPreparing(true)` meanwhile).
    static func make(locale: Locale, hints: [String], onPreparing: @escaping @MainActor (Bool) -> Void) async throws -> SpeechAnalyzerSession {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { throw SetupError.unsupportedLocale }
        let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [.volatileResults],
                                            attributeOptions: [])
        let modules: [any SpeechModule] = [transcriber]
        _ = try? await AssetInventory.reserve(locale: supported)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            await onPreparing(true)
            defer { Task { @MainActor in onPreparing(false) } }
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else { throw SetupError.noAudioFormat }
        let analyzer = SpeechAnalyzer(modules: modules)
        if !hints.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = hints
            try? await analyzer.setContext(context)
        }
        try? await analyzer.prepareToAnalyze(in: format)
        return SpeechAnalyzerSession(analyzer: analyzer, transcriber: transcriber, format: format)
    }

    /// Starts analysis. `onResult(text, isFinal)` arrives on the main actor for each segment update.
    func start(onResult: @escaping @MainActor (String, Bool) -> Void, onError: @escaping @MainActor (Error) -> Void) async throws {
        let transcriber = self.transcriber
        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    let isFinal = result.isFinal
                    await onResult(text, isFinal)
                }
            } catch {
                await onError(error)
            }
        }
        try await analyzer.start(inputSequence: inputs)
    }

    /// Called on the audio thread with microphone buffers.
    func append(_ buffer: AVAudioPCMBuffer) {
        guard let converted = converter.convert(buffer) else { return }
        continuation.yield(AnalyzerInput(buffer: converted))
    }

    /// Ends the audio and waits for the last words to be finalised.
    func finish() async {
        continuation.finish()
        do {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            await analyzer.cancelAndFinishNow()
        }
        _ = await resultsTask?.value
    }

    func cancel() async {
        continuation.finish()
        resultsTask?.cancel()
        await analyzer.cancelAndFinishNow()
    }
}
