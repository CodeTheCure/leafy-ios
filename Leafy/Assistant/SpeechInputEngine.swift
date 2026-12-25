import AVFoundation
import Foundation
import Observation
import OSLog
import Speech

/// On-device speech in, shared by the assistant and dictation (one listener at a time).
/// iOS 26: `SpeechAnalyzer` + `SpeechTranscriber`; earlier (or if that can't run): `SFSpeechRecognizer`
/// with `requiresOnDeviceRecognition` — audio never leaves the phone. A live transcript, an input level
/// for meters, and a generous end-of-speech pause (`AppSettings.endOfSpeechSilence`).
@MainActor
@Observable
final class SpeechInputEngine {
    static let shared = SpeechInputEngine()

    enum Backend: String, Sendable {
        case analyzer = "apple-speech-analyzer"
        case recognizer = "apple-sfspeech"
    }

    /// No words at all for this long → stop and say nothing was heard.
    static let noSpeechTimeout: TimeInterval = 10
    /// Hard cap on one listening turn.
    static let maxListening: TimeInterval = 90
    /// Loudness that counts as the person still talking once they've started.
    static let speakingLevel: Float = 0.6

    private(set) var isRunning = false
    private(set) var transcript = ""
    private(set) var level: Float = 0
    /// The on-device speech model is downloading (first use on iOS 26).
    private(set) var isPreparing = false
    private(set) var backend: Backend?
    /// The microphone is really being captured. Only then may the screen say "Listening".
    private(set) var isCapturing = false

    @ObservationIgnored private let log = Logger(subsystem: "org.codethecure.leafy", category: "speech")
    @ObservationIgnored private var audioEngine: AVAudioEngine?
    @ObservationIgnored private var pipe: SpeechAudioPipe?
    @ObservationIgnored private var recognitionTask: SFSpeechRecognitionTask?
    @ObservationIgnored private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var analyzerSession: AnyObject?
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var onPartial: ((String) -> Void)?
    @ObservationIgnored private var onLevel: ((Float) -> Void)?
    @ObservationIgnored private var onFinal: ((String) -> Void)?
    @ObservationIgnored private var silence: TimeInterval = AppSettings.defaultSilence
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var lastActivity = Date()
    @ObservationIgnored private var heardSomething = false
    @ObservationIgnored private var finalizedText = ""
    @ObservationIgnored private var volatileText = ""
    @ObservationIgnored private var finishing = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var onCapturing: (() -> Void)?
    @ObservationIgnored private var onCancel: (() -> Void)?
    @ObservationIgnored private var onInterrupted: ((String) -> Void)?

    /// Starts listening. Partial text, levels and the final text arrive on the main actor; `onFinal`
    /// is called once (after end-of-speech silence, `stop()`, or with "" when nothing was heard).
    /// `onCancel` replaces it after `cancel()`, and `onInterrupted` (when given) after a phone call or
    /// the like takes the microphone, so half a sentence isn't acted on.
    func start(hints: [String] = [], silence: TimeInterval, onPartial: @escaping (String) -> Void,
               onLevel: @escaping (Float) -> Void = { _ in }, onCapturing: @escaping () -> Void = {},
               onCancel: @escaping () -> Void = {}, onInterrupted: ((String) -> Void)? = nil,
               onFinal: @escaping (String) -> Void) async throws {
        guard !isRunning else { throw SpeechInputError.busy }
        isRunning = true
        generation += 1
        let current = generation
        transcript = ""
        finalizedText = ""
        volatileText = ""
        level = 0
        heardSomething = false
        finishing = false
        self.silence = min(max(silence, AppSettings.silenceRange.lowerBound), AppSettings.silenceRange.upperBound)
        self.onPartial = onPartial
        self.onLevel = onLevel
        self.onFinal = onFinal
        self.onCapturing = onCapturing
        self.onCancel = onCancel
        self.onInterrupted = onInterrupted
        do {
            guard await SpeechAudioSession.requestMicrophone() else { throw SpeechInputError.microphoneDenied }
            guard current == generation else { return }
            try SpeechAudioSession.activateForListening()
            // The microphone first: words said while the recognizer loads are kept and handed over.
            try startAudio()
            isCapturing = true
            self.onCapturing?()
            try await startRecognition(hints: hints, generation: current)
            guard current == generation else { return }
            startedAt = Date()
            lastActivity = startedAt
            startMonitor(generation: current)
            observeAudioChanges()
        } catch {
            // A newer session owns the state now; leave it alone.
            guard current == generation else { return }
            cancelRecognition()
            teardown()
            SpeechAudioSession.deactivate()
            throw (error as? SpeechInputError) ?? SpeechInputError.recognizer("Leafy couldn't start listening. Please try again, or type instead.")
        }
    }

    /// Delivers what was heard so far right away, without waiting for the last words.
    func finishNow() {
        guard isRunning else { return }
        finishing = true
        deliverFinal(generation: generation)
    }

    /// Stops listening and delivers what was heard.
    func stop() {
        guard isRunning, !finishing else { return }
        finishing = true
        stopAudio()
        let current = generation
        if let request = recognitionRequest {
            request.endAudio()
            // The recognizer normally sends its final result within a moment; don't wait forever.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.deliverFinal(generation: current)
            }
        } else if #available(iOS 26.0, *), let session = analyzerSession as? SpeechAnalyzerSession {
            Task { @MainActor [weak self] in
                await session.finish()
                self?.deliverFinal(generation: current)
            }
            // Never wait more than a few seconds for the last words.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(3))
                self?.deliverFinal(generation: current)
            }
        } else {
            deliverFinal(generation: current)
        }
    }

    /// Stops without delivering anything.
    func cancel() {
        guard isRunning else { return }
        let callback = onCancel
        generation += 1
        cancelRecognition()
        teardown()
        SpeechAudioSession.deactivate()
        callback?()
    }

    private func cancelRecognition() {
        recognitionTask?.cancel()
        if #available(iOS 26.0, *), let session = analyzerSession as? SpeechAnalyzerSession {
            Task { await session.cancel() }
        }
    }

    // MARK: - Recognition backends

    private func startRecognition(hints: [String], generation current: Int) async throws {
        if #available(iOS 26.0, *), SpeechAnalyzerSession.isSupported {
            do {
                let session = try await SpeechAnalyzerSession.make(locale: Locale.current, hints: hints) { [weak self] preparing in
                    self?.isPreparing = preparing
                }
                try await session.start(onResult: { [weak self] text, isFinal in
                    guard let self, self.generation == current else { return }
                    self.analyzerResult(text, isFinal: isFinal)
                }, onError: { [weak self] error in
                    self?.log.error("Speech analyzer error: \(error.localizedDescription, privacy: .public)")
                })
                guard current == generation else {
                    await session.cancel()
                    return
                }
                analyzerSession = session
                backend = .analyzer
                pipe?.attach { buffer in session.append(buffer) }
                return
            } catch {
                guard current == generation else { return }
                isPreparing = false
                log.notice("Speech analyzer unavailable, using SFSpeechRecognizer: \(error.localizedDescription, privacy: .public)")
            }
        }
        try await startRecognizer(hints: hints, generation: current)
    }

    private func startRecognizer(hints: [String], generation current: Int) async throws {
        guard await SpeechAudioSession.requestSpeech() else { throw SpeechInputError.speechDenied }
        guard current == generation else { return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")) else {
            throw SpeechInputError.onDeviceUnavailable
        }
        guard recognizer.supportsOnDeviceRecognition else { throw SpeechInputError.onDeviceUnavailable }
        guard recognizer.isAvailable else {
            throw SpeechInputError.recognizer("Speech recognition isn't available right now. Please try again in a moment, or type instead.")
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = Array(hints.prefix(100))
        recognitionTask = recognizer.recognitionTask(with: request, resultHandler: Self.resultHandler { [weak self] text, isFinal, failed in
            guard let self, self.generation == current else { return }
            self.recognizerResult(text, isFinal: isFinal, failed: failed)
        })
        recognitionRequest = request
        backend = .recognizer
        pipe?.attach(request: request)
    }

    /// Built outside the main actor: the recognizer calls back on its own queue.
    nonisolated private static func resultHandler(_ forward: @escaping @MainActor (String?, Bool, Bool) -> Void)
        -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in forward(text, isFinal, failed) }
        }
    }

    private func recognizerResult(_ text: String?, isFinal: Bool, failed: Bool) {
        if let text, !text.isEmpty { updateTranscript(text) }
        if isFinal || (failed && finishing) {
            deliverFinal(generation: generation)
        } else if failed, !finishing {
            // The recognizer gave up (often "no speech"): finish with whatever we have.
            stop()
        }
    }

    private func analyzerResult(_ text: String, isFinal: Bool) {
        if isFinal {
            finalizedText = [finalizedText, text.trimmingCharacters(in: .whitespaces)].filter { !$0.isEmpty }.joined(separator: " ")
            volatileText = ""
        } else {
            volatileText = text.trimmingCharacters(in: .whitespaces)
        }
        updateTranscript([finalizedText, volatileText].filter { !$0.isEmpty }.joined(separator: " "))
    }

    private func updateTranscript(_ text: String) {
        guard text != transcript else { return }
        transcript = text
        if !text.trimmingCharacters(in: .whitespaces).isEmpty {
            heardSomething = true
            lastActivity = Date()
        }
        onPartial?(text)
    }

    // MARK: - Audio

    private func startAudio() throws {
        let engine = AVAudioEngine()
        let pipe = SpeechAudioPipe { level in
            Task { @MainActor in SpeechInputEngine.shared.updateLevel(level) }
        }
        try install(pipe, on: engine)
        audioEngine = engine
        self.pipe = pipe
    }

    private func install(_ pipe: SpeechAudioPipe, on engine: AVAudioEngine) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechInputError.noMicrophone }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: SpeechAudioPipe.tapBlock(for: pipe))
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw SpeechInputError.audio("Leafy couldn't start the microphone. Please try again, or type instead.")
        }
    }

    private func stopAudio() {
        pipe?.detach()
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil
        level = 0
        onLevel?(0)
    }

    fileprivate func updateLevel(_ value: Float) {
        guard isRunning, !finishing else { return }
        level = value
        onLevel?(value)
        if heardSomething && value >= Self.speakingLevel { lastActivity = Date() }
    }

    // MARK: - End of speech

    private func startMonitor(generation current: Int) {
        monitor?.cancel()
        monitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, self.generation == current, self.isRunning, !self.finishing else { return }
                let now = Date()
                let quietFor = now.timeIntervalSince(self.lastActivity)
                let listeningFor = now.timeIntervalSince(self.startedAt)
                if self.heardSomething && quietFor >= self.silence { self.stop() }
                else if !self.heardSomething && listeningFor >= max(Self.noSpeechTimeout, self.silence * 4) { self.stop() }
                else if listeningFor >= Self.maxListening { self.stop() }
            }
        }
    }

    private func observeAudioChanges() {
        guard observers.isEmpty else { return }
        let interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                  object: nil, queue: .main) { notification in
            let began = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began
            guard began else { return }
            Task { @MainActor in SpeechInputEngine.shared.interrupt() }
        }
        // Plugging in or removing headphones stops the engine; start it again on the new input.
        let route = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                           object: nil, queue: .main) { _ in
            Task { @MainActor in SpeechInputEngine.shared.restartAudio() }
        }
        observers = [interruption, route]
    }

    private func interrupt() {
        guard isRunning, !finishing else { return }
        guard let callback = onInterrupted else { return stop() }
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        onCancel = nil
        cancel()
        callback(text)
    }

    private func restartAudio() {
        guard isRunning, !finishing, let engine = audioEngine, let pipe, !engine.isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        do {
            try install(pipe, on: engine)
        } catch {
            log.error("Microphone did not restart: \(error.localizedDescription, privacy: .public)")
            interrupt()
        }
    }

    private func deliverFinal(generation current: Int) {
        guard isRunning, current == generation else { return }
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let callback = onFinal
        generation += 1
        cancelRecognition()
        teardown()
        SpeechAudioSession.deactivate()
        callback?(text)
    }

    private func teardown() {
        monitor?.cancel()
        monitor = nil
        stopAudio()
        recognitionRequest = nil
        recognitionTask = nil
        analyzerSession = nil
        onPartial = nil
        onLevel = nil
        onFinal = nil
        onCapturing = nil
        onCancel = nil
        onInterrupted = nil
        isCapturing = false
        pipe = nil
        isRunning = false
        isPreparing = false
        finishing = false
    }
}
