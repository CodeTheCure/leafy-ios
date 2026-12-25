import AuthenticationServices
import Foundation
import LeafySync
import Supabase

/// Sign-in (Apple, Google, email code), sign-out and the recovery-key flows used by Settings and onboarding.
extension SyncService {
    // MARK: - Sign in with Apple

    /// Configures the `SignInWithAppleButton` request: email scope and the SHA-256 of a fresh nonce.
    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = SyncAppleNonce.make()
        appleNonce = nonce
        request.requestedScopes = [.email]
        request.nonce = nonce.hashed
    }

    /// Exchanges Apple's ID token for a Supabase session (`signInWithIdToken`, raw nonce).
    func completeAppleSignIn(_ result: Result<ASAuthorization, Error>) async {
        guard let client else { return }
        switch result {
        case .failure(let error):
            signInError = SyncErrorText.signInMessage(for: error)
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let idToken = String(data: tokenData, encoding: .utf8),
                  let nonce = appleNonce else {
                signInError = SyncErrorText.signInFailed
                return
            }
            isBusy = true
            defer { isBusy = false }
            do {
                try await client.auth.signInWithIdToken(
                    credentials: OpenIDConnectCredentials(provider: .apple, idToken: idToken, nonce: nonce.raw))
                signInError = nil
            } catch {
                log.error("Apple sign-in failed: \(error.localizedDescription, privacy: .public)")
                signInError = SyncErrorText.signInMessage(for: error)
            }
            appleNonce = nil
        }
    }

    // MARK: - Google (Supabase OAuth + PKCE in ASWebAuthenticationSession)

    func signInWithGoogle() async {
        guard let client else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await client.auth.signInWithOAuth(provider: .google, redirectTo: SyncConfig.redirectURL,
                                                  configure: { session in
                                                      session.prefersEphemeralWebBrowserSession = false
                                                  })
            signInError = nil
        } catch {
            log.error("Google sign-in failed: \(error.localizedDescription, privacy: .public)")
            signInError = SyncErrorText.signInMessage(for: error)
        }
    }

    // MARK: - Email one-time code

    /// Sends a 6-digit code. Returns true when the email went out.
    func sendEmailCode(to email: String) async -> Bool {
        guard let client else { return false }
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SyncEmailCode.isPlausibleEmail(trimmed) else {
            signInError = "That email address doesn't look complete. Check it and try again."
            return false
        }
        isBusy = true
        defer { isBusy = false }
        do {
            try await client.auth.signInWithOTP(email: trimmed, redirectTo: SyncConfig.redirectURL, shouldCreateUser: true)
            signInError = nil
            return true
        } catch {
            log.error("Email code request failed: \(error.localizedDescription, privacy: .public)")
            signInError = SyncErrorText.isOffline(error) ? SyncErrorText.offline : SyncErrorText.codeMessage(for: error)
            return false
        }
    }

    /// Checks the code. Returns true when signed in.
    func verifyEmailCode(_ code: String, email: String) async -> Bool {
        guard let client else { return false }
        let digits = SyncEmailCode.sanitize(code)
        guard SyncEmailCode.isComplete(digits) else {
            signInError = "Enter all \(SyncEmailCode.length) digits from the email."
            return false
        }
        isBusy = true
        defer { isBusy = false }
        do {
            try await client.auth.verifyOTP(email: email.trimmingCharacters(in: .whitespacesAndNewlines), token: digits,
                                            type: .email)
            signInError = nil
            return true
        } catch {
            log.error("Email code check failed: \(error.localizedDescription, privacy: .public)")
            signInError = SyncErrorText.codeMessage(for: error)
            return false
        }
    }

    func clearSignInError() {
        signInError = nil
    }

    // MARK: - Sign out

    /// "Sign out" keeps everything on this iPhone (and the data key, so signing back in needs no
    /// recovery key). "Forget this device" also removes the data key from the Keychain.
    func signOut(forgetDevice: Bool) async {
        let userId = account?.userId ?? defaults.dataOwner
        let wasBusy = isBusy
        isBusy = true
        defer { isBusy = wasBusy }
        if let client {
            do {
                try await client.auth.signOut(scope: .local)
            } catch {
                // The local session is removed before the network call, so this only affects the server side.
                log.info("Sign-out request didn't reach the server: \(error.localizedDescription, privacy: .public)")
            }
        }
        await resetAfterSignOut(forgetDevice: forgetDevice, userId: userId)
    }

    // MARK: - Recovery key

    /// New device: unlock with the typed or scanned key. Throws errors with plain messages
    /// (`SyncErrorText.message(for:)`), e.g. "That recovery key doesn't match."
    func unlock(withRecoveryKey text: String) async throws {
        guard let account, let keyManager else { return }
        isBusy = true
        defer { isBusy = false }
        let dataKey = try await keyManager.unlock(userId: account.userId, recoveryKeyText: text)
        lastError = nil
        activate(dataKey)
    }

    /// "Create a new recovery key": re-wraps the same data key; the old key stops working.
    func createNewRecoveryKey() async throws {
        guard let account, let keyManager else { return }
        isBusy = true
        defer { isBusy = false }
        let key = try await keyManager.rotateRecoveryKey(userId: account.userId)
        guard self.account?.userId == account.userId else { return }
        recoveryKeyToSave = key
    }

    /// The person saved or removed an AI key in Settings.
    func aiKeyChanged(providerId: String, removed: Bool) {
        secrets?.noteEdit(providerId: providerId, removed: removed)
        if removed { CloudConsent.keyRemoved(providerId: providerId) }
        scheduleSync(reason: "AI key changed")
    }

    /// The "Use my AI keys on my other devices" toggle changed.
    func aiKeySharingChanged() {
        scheduleSync(reason: "ai keys")
    }
}
