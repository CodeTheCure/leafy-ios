import Foundation
import LeafyAssistantKit
import OSLog

/// Shared HTTPS plumbing for the cloud providers: an ephemeral session (nothing cached on disk),
/// plain-language errors for 401 / 429 / 5xx / offline, and SSE line streaming.
enum AIHTTP {
    static let log = Logger(subsystem: "org.codethecure.leafy", category: "ai")

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 180
        configuration.waitsForConnectivity = false
        configuration.httpAdditionalHeaders = ["user-agent": "Leafy-iOS"]
        return URLSession(configuration: configuration)
    }()

    /// Plain words for an HTTP failure from `provider` ("Claude", "Groq").
    static func error(status: Int, message: String?, provider: String) -> AIServiceError {
        log.error("\(provider, privacy: .public) HTTP \(status): \(message ?? "", privacy: .private)")
        let detail = (message ?? "").lowercased()
        switch status {
        case 401, 403:
            return .notConfigured("Your \(provider) key didn't work. Check it in Settings → AI.")
        case 402:
            return .server("Your \(provider) account is out of credit. You can add credit with \(provider), or switch to On this iPhone in Settings → AI.")
        case 400 where detail.contains("credit"):
            return .server("Your \(provider) account is out of credit. You can add credit with \(provider), or switch to On this iPhone in Settings → AI.")
        case 404:
            return .server("That \(provider) model isn't available on your account. Pick another model in Settings → AI.")
        case 413:
            return .server("That was too long to send. Please try something shorter.")
        case 429:
            return .server("\(provider) is busy right now. Please try again in a minute.")
        case 500...599:
            return .server("\(provider) is having trouble right now. Please try again soon.")
        default:
            return .server("\(provider) couldn't handle that request. Please try again.")
        }
    }

    /// Maps transport errors to plain words; passes `AIServiceError` through.
    static func map(_ error: Error, provider: String) -> AIServiceError {
        if let known = error as? AIServiceError { return known }
        if error is CancellationError { return .cancelled }
        if let stream = error as? ClaudeStreamError {
            log.error("Claude stream error \(stream.type, privacy: .public): \(stream.message, privacy: .private)")
            return stream.type == "overloaded_error" || stream.type == "rate_limit_error"
                ? .server("\(provider) is busy right now. Please try again in a minute.")
                : .server("\(provider) stopped partway through. Please try again.")
        }
        if let stream = error as? GroqStreamError {
            log.error("Groq stream error: \(stream.message, privacy: .private)")
            return .server("\(provider) stopped partway through. Please try again.")
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return .cancelled
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                return .network("You're offline. I can still do simple things like timers, reminders and notes.")
            case .timedOut:
                return .network("\(provider) took too long to answer. Please try again.")
            default:
                return .network("Leafy couldn't reach \(provider). Check your connection and try again.")
            }
        }
        log.error("\(provider, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        return .server("Something went wrong with \(provider). Please try again.")
    }

    /// Reads an error body (bounded) from a byte stream.
    static func collect(_ bytes: URLSession.AsyncBytes, limit: Int = 32_000) async -> Data {
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count >= limit { break }
            }
        } catch {
            // Best effort: the status code already says what went wrong.
        }
        return data
    }

    /// Opens a streaming request and checks the status; returns the byte stream on success.
    static func open(_ request: URLRequest, provider: String,
                     errorMessage: (Data) -> String?) async throws -> URLSession.AsyncBytes {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIServiceError.network("Leafy couldn't reach \(provider). Check your connection and try again.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = await collect(bytes)
            throw error(status: http.statusCode, message: errorMessage(body), provider: provider)
        }
        return bytes
    }
}
