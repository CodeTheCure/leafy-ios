import AuthenticationServices
import Foundation
import LeafySync
import Supabase

/// Turns sync, auth and network failures into short, plain sentences that say what happened and
/// what happens next. No "Oops", no exclamation marks, no error codes up front.
enum SyncErrorText {
    static let offline = "You're offline. Leafy will sync when you're back online."
    static let generic = "Sync didn't finish. Leafy will try again soon."
    static let server = "The sync server had a problem. Leafy will try again soon."
    static let signInFailed = "Signing in didn't work. Check your connection and try again."
    static let codeRejected = "That code didn't work. Check it, or send a new one."
    static let sessionExpired = "Your sign-in expired. Sign in again to keep syncing."

    /// Plain words for a failure during sync.
    static func message(for error: Error) -> String {
        if let known = (error as? LocalizedError).flatMap(knownMessage(for:)) { return known }
        if let urlError = urlError(in: error) { return message(for: urlError) }
        if let authError = error as? AuthError {
            switch authError {
            case .sessionMissing: return sessionExpired
            default: return generic
            }
        }
        if error is PostgrestError { return server }
        return generic
    }

    /// Plain words for a sign-in failure, or nil when the person simply cancelled.
    static func signInMessage(for error: Error) -> String? {
        if isCancellation(error) { return nil }
        if let urlError = urlError(in: error) { return message(for: urlError) }
        return signInFailed
    }

    /// Plain words for a rejected email code.
    static func codeMessage(for error: Error) -> String {
        if let urlError = urlError(in: error) { return message(for: urlError) }
        if let authError = error as? AuthError {
            let text = authError.message.lowercased()
            if text.contains("expired") || text.contains("invalid") || text.contains("token") { return codeRejected }
            if text.contains("rate") || text.contains("too many") || text.contains("seconds") {
                return "Leafy asked for codes too quickly. Wait a minute, then try again."
            }
        }
        return codeRejected
    }

    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let authorization = error as? ASAuthorizationError, authorization.code == .canceled { return true }
        if let web = error as? ASWebAuthenticationSessionError, web.code == .canceledLogin { return true }
        if let urlError = urlError(in: error), urlError.code == .cancelled { return true }
        return false
    }

    static func isOffline(_ error: Error) -> Bool {
        guard let urlError = urlError(in: error) else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff]
            .contains(urlError.code)
    }

    private static func knownMessage(for error: LocalizedError) -> String? {
        switch error {
        case is RecoveryKeyError, is SyncKeyError, is SyncRemoteError: return error.errorDescription
        default: return nil
        }
    }

    private static func message(for urlError: URLError) -> String {
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return offline
        case .timedOut:
            return "The sync server took too long to answer. Leafy will try again."
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed:
            return "Leafy couldn't reach the sync server. It will try again."
        default:
            return generic
        }
    }

    /// Finds a `URLError` even when the SDK wraps it in its own error enums.
    static func urlError(in error: Error) -> URLError? {
        findURLError(in: error, depth: 0)
    }

    private static let maxUnwrapDepth = 5

    private static func findURLError(in value: Any, depth: Int) -> URLError? {
        if let error = value as? Error {
            if let urlError = error as? URLError { return urlError }
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain { return URLError(URLError.Code(rawValue: nsError.code)) }
            if depth < maxUnwrapDepth, let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error,
               let found = findURLError(in: underlying, depth: depth + 1) {
                return found
            }
        }
        guard depth < maxUnwrapDepth else { return nil }
        for child in Mirror(reflecting: value).children {
            if let found = findURLError(in: child.value, depth: depth + 1) { return found }
        }
        return nil
    }
}
