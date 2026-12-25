import AVFoundation
import Speech

/// Plain-language reasons listening can't start. Typing always still works.
enum SpeechInputError: LocalizedError, Equatable {
    case microphoneDenied
    case speechDenied
    case noMicrophone
    case onDeviceUnavailable
    case busy
    case audio(String)
    case recognizer(String)

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Leafy can't use the microphone. You can allow it in the Settings app under Leafy, or type instead."
        case .speechDenied:
            return "Speech recognition is off for Leafy. You can allow it in the Settings app under Leafy, or type instead."
        case .noMicrophone:
            return "There's no microphone available right now. You can type instead."
        case .onDeviceUnavailable:
            return "On-device speech isn't available for your language on this iPhone, so Leafy won't listen. You can type instead."
        case .busy:
            return "Leafy is already listening. Finish that first, then try again."
        case .audio(let message), .recognizer(let message):
            return message
        }
    }
}

/// The shared audio session: record while listening, play while speaking, then let other audio resume.
enum SpeechAudioSession {
    static func activateForListening() throws {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement,
                                    options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            throw SpeechInputError.audio("Leafy couldn't start the microphone. Please try again.")
        }
        guard session.isInputAvailable else { throw SpeechInputError.noMicrophone }
    }

    static func activateForSpeaking() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
    }

    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Asks for the microphone if needed.
    static func requestMicrophone() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    /// Asks for speech recognition if needed.
    static func requestSpeech() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .denied, .restricted: return false
        default:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status == .authorized) }
            }
        }
    }
}

/// Receives microphone buffers on the audio thread and fans them out: input level, the classic
/// recognizer request, or the iOS 26 analyzer. Thread-safe; never touches the main actor directly.
final class SpeechAudioPipe: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var sink: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private let onLevel: @Sendable (Float) -> Void
    private var lastLevelAt = Date.distantPast
    /// Audio captured before the recognizer was ready (about the last 30 seconds).
    private var backlog: [AVAudioPCMBuffer] = []
    static let backlogLimit = 1_400

    var backlogCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return backlog.count
    }

    init(onLevel: @escaping @Sendable (Float) -> Void) {
        self.onLevel = onLevel
    }

    func attach(request: SFSpeechAudioBufferRecognitionRequest) {
        lock.lock()
        defer { lock.unlock() }
        self.request = request
        backlog.forEach(request.append)
        backlog = []
    }

    func attach(sink: @escaping @Sendable (AVAudioPCMBuffer) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        self.sink = sink
        backlog.forEach(sink)
        backlog = []
    }

    func detach() {
        lock.lock()
        request = nil
        sink = nil
        backlog = []
        lock.unlock()
    }

    func handle(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        // Delivered under the lock so buffered and live audio stay in order.
        if request == nil && sink == nil {
            if let copy = Self.copy(buffer) { backlog.append(copy) }
            if backlog.count > Self.backlogLimit { backlog.removeFirst() }
        } else {
            request?.append(buffer)
            sink?(buffer)
        }
        let now = Date()
        let reportLevel = now.timeIntervalSince(lastLevelAt) >= 0.05
        if reportLevel { lastLevelAt = now }
        lock.unlock()
        if reportLevel { onLevel(Self.level(of: buffer)) }
    }

    /// The engine reuses its buffers, so anything kept has to be copied.
    static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
        copy.frameLength = buffer.frameLength
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (from, to) in zip(source, target) {
            guard let input = from.mData, let output = to.mData else { continue }
            memcpy(output, input, Int(min(from.mDataByteSize, to.mDataByteSize)))
        }
        return copy
    }

    /// 0…1 loudness from the RMS of the first channel (−50 dB → 0, 0 dB → 1).
    static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for index in 0..<count { sum += channel[index] * channel[index] }
        let rms = sqrt(sum / Float(count))
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return min(max((decibels + 50) / 50, 0), 1)
    }

    /// The tap block, built outside any actor so it is safe to call on the audio thread.
    static func tapBlock(for pipe: SpeechAudioPipe) -> AVAudioNodeTapBlock {
        { buffer, _ in pipe.handle(buffer) }
    }
}

/// Converts microphone buffers to the format a speech model wants.
final class SpeechBufferConverter: @unchecked Sendable {
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?

    init(target: AVAudioFormat) {
        self.target = target
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == target { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var provided = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if provided {
                inputStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            inputStatus.pointee = .haveData
            return buffer
        }
        return status == .error || output.frameLength == 0 ? nil : output
    }
}
