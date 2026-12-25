import Foundation

/// Public Supabase client config from Info.plist (`LeafySupabaseURL` / `LeafySupabaseAnonKey`, filled
/// from `Config/Secrets.xcconfig`). When either is missing, empty or an unexpanded `$(…)`, sync is
/// off and Leafy never touches the network for it (docs/SYNC.md §1).
struct SyncConfig: Equatable, Sendable {
    let url: URL
    let anonKey: String

    static let urlInfoKey = "LeafySupabaseURL"
    static let anonKeyInfoKey = "LeafySupabaseAnonKey"
    /// OAuth / magic-link callback (`CFBundleURLSchemes` already lists `leafy`).
    static let redirectURL = URL(string: "leafy://auth-callback")!
    private static let placeholderHost = "your-project-ref"
    private static let placeholderKey = "your-anon-public-key"

    static func load(from bundle: Bundle = .main) -> SyncConfig? {
        parse(url: bundle.object(forInfoDictionaryKey: urlInfoKey) as? String,
              anonKey: bundle.object(forInfoDictionaryKey: anonKeyInfoKey) as? String)
    }

    /// Pure parsing so the rules are testable. HTTPS only, except a local Supabase on localhost.
    static func parse(url rawURL: String?, anonKey rawKey: String?) -> SyncConfig? {
        guard let urlText = cleaned(rawURL), let key = cleaned(rawKey) else { return nil }
        guard let url = URL(string: urlText), let host = url.host, !host.isEmpty, let scheme = url.scheme?.lowercased() else {
            return nil
        }
        let isLocal = host == "localhost" || host == "127.0.0.1"
        guard scheme == "https" || (scheme == "http" && isLocal) else { return nil }
        guard !key.contains(" ") else { return nil }
        // The unedited example values from Config/Secrets.example.xcconfig mean "not set up".
        guard !host.contains(placeholderHost), key != placeholderKey else { return nil }
        return SyncConfig(url: url, anonKey: key)
    }

    private static func cleaned(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        guard !trimmed.contains("$(") else { return nil }
        return trimmed
    }
}
