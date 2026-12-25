import AuthenticationServices
import CryptoKit
import Foundation
import Supabase

/// How the person signed in, for the account card.
enum SyncSignInMethod: String, CaseIterable, Identifiable, Sendable {
    case apple, google, email

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apple: return "Apple"
        case .google: return "Google"
        case .email: return "Email code"
        }
    }

    var systemImage: String {
        switch self {
        case .apple: return "apple.logo"
        case .google: return "globe"
        case .email: return "envelope"
        }
    }

    init?(provider: String?) {
        switch provider?.lowercased() {
        case "apple": self = .apple
        case "google": self = .google
        case "email": self = .email
        default: return nil
        }
    }
}

/// The signed-in account, as shown in Settings.
struct SyncAccount: Equatable, Sendable {
    /// Lowercase UUID string — exactly what the server's `auth.uid()` returns and what the AAD uses.
    var userId: String
    var email: String?
    var method: SyncSignInMethod?

    init(user: User) {
        userId = user.id.uuidString.lowercased()
        email = user.email.flatMap { $0.isEmpty ? nil : $0 }
        method = SyncSignInMethod(provider: user.appMetadata["provider"]?.stringValue)
    }

    init(userId: String, email: String?, method: SyncSignInMethod?) {
        self.userId = userId
        self.email = email
        self.method = method
    }

    /// "Signed in with Apple as sam@example.com" style summary.
    var summary: String {
        let via = method.map { $0 == .email ? "an email code" : $0.title }
        switch (via, email) {
        case let (via?, email?): return "Signed in with \(via) as \(email)"
        case let (via?, nil): return "Signed in with \(via)"
        case let (nil, email?): return "Signed in as \(email)"
        default: return "Signed in"
        }
    }
}

/// Sign in with Apple nonce: the raw value goes to Supabase, its SHA-256 goes to Apple.
struct SyncAppleNonce: Equatable {
    let raw: String

    var hashed: String {
        SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func make(length: Int = 32) -> SyncAppleNonce {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        var generator = SystemRandomNumberGenerator()
        let raw = String((0..<length).map { _ in charset.randomElement(using: &generator)! })
        return SyncAppleNonce(raw: raw)
    }
}

/// Email one-time code: six digits, typed or pasted.
enum SyncEmailCode {
    static let length = 6

    /// Digits only, at most six.
    static func sanitize(_ input: String) -> String {
        String(input.filter(\.isASCII).filter(\.isNumber).prefix(length))
    }

    static func isComplete(_ code: String) -> Bool {
        code.count == length && code.allSatisfy(\.isNumber)
    }

    /// A light check before asking the server: something@something.something, no spaces.
    static func isPlausibleEmail(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(" "), trimmed.count <= 254 else { return false }
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1]
        guard let dot = domain.lastIndex(of: "."), dot != domain.startIndex else { return false }
        return domain.distance(from: dot, to: domain.endIndex) > 2
    }
}
