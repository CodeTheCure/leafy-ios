import AuthenticationServices
import SwiftUI

/// Sign in with Apple, Google or an emailed code. Used by Settings and onboarding.
struct AccountSignInPanel: View {
    @Environment(\.colorScheme) private var colorScheme
    var sync: SyncService
    @State private var isShowingEmail = false

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            SignInWithAppleButton(.signIn) { request in
                sync.prepareAppleRequest(request)
            } onCompletion: { result in
                Task { await sync.completeAppleSignIn(result) }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 48)
            .clipShape(Capsule())
            .disabled(sync.isBusy)
            .accessibilityLabel("Sign in with Apple")

            Button {
                Task { await sync.signInWithGoogle() }
            } label: {
                Label("Continue with Google", systemImage: "g.circle")
            }
            .buttonStyle(.leafy(.ghost))
            .disabled(sync.isBusy)
            .accessibilityHint("Opens Google's sign-in page.")

            if isShowingEmail {
                AccountEmailCodeForm(sync: sync)
                    .transition(.opacity)
            } else {
                Button {
                    sync.clearSignInError()
                    withAnimation(LeafyMotion.reduced) { isShowingEmail = true }
                } label: {
                    Label("Email me a code", systemImage: "envelope")
                }
                .buttonStyle(.leafy(.ghost))
                .disabled(sync.isBusy)
            }

            if let error = sync.signInError, !isShowingEmail {
                AccountInlineMessage(text: error, kind: .warning)
            }

            Text("Leafy encrypts your data on this iPhone before it syncs. The server never sees what you write.")
                .font(.footnote)
                .foregroundStyle(Color.lfInkFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Email → 6-digit code, with resend. No timers, no pressure.
struct AccountEmailCodeForm: View {
    var sync: SyncService
    @State private var email = ""
    @State private var code = ""
    @State private var sentTo: String?
    @State private var resentConfirmation = false
    @FocusState private var focus: Field?

    private enum Field { case email, code }

    var body: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.m) {
            if let sentTo {
                codeStep(sentTo)
            } else {
                emailStep
            }
            if let error = sync.signInError {
                AccountInlineMessage(text: error, kind: .warning)
            }
        }
        .padding(LeafySpacing.m)
        .background(Color.lfSurface2, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
    }

    private var emailStep: some View {
        VStack(alignment: .leading, spacing: LeafySpacing.s) {
            Text("Your email")
                .font(.lfCallout.weight(.medium))
                .foregroundStyle(Color.lfInk)
            TextField("name@example.com", text: $email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .focused($focus, equals: .email)
                .onSubmit(send)
                .accountFieldStyle()
                .accessibilityLabel("Email address")
            Button(action: send) {
                if sync.isBusy { ProgressView().tint(Color.lfAccentInk) } else { Text("Send code") }
            }
            .buttonStyle(.leafyPrimary)
            .disabled(sync.isBusy || email.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear { focus = .email }
    }

    private func codeStep(_ address: String) -> some View {
        VStack(alignment: .leading, spacing: LeafySpacing.s) {
            Text("We sent a 6-digit code to \(address).")
                .font(.lfCallout)
                .foregroundStyle(Color.lfInk)
                .fixedSize(horizontal: false, vertical: true)
            TextField("123456", text: $code)
                .textContentType(.oneTimeCode)
                .keyboardType(.numberPad)
                .font(.system(.title2, design: .monospaced).weight(.semibold))
                .focused($focus, equals: .code)
                .accountFieldStyle()
                .onChange(of: code) { _, newValue in
                    let digits = SyncEmailCode.sanitize(newValue)
                    if digits != newValue { code = digits }
                    if SyncEmailCode.isComplete(digits) { verify() }
                }
                .accessibilityLabel("Six-digit code")
            Button(action: verify) {
                if sync.isBusy { ProgressView().tint(Color.lfAccentInk) } else { Text("Sign in") }
            }
            .buttonStyle(.leafyPrimary)
            .disabled(sync.isBusy || !SyncEmailCode.isComplete(code))
            HStack(spacing: LeafySpacing.s) {
                Button("Send a new code", action: resend)
                    .buttonStyle(ChipButtonStyle())
                    .disabled(sync.isBusy)
                Button("Use a different email") {
                    sync.clearSignInError()
                    code = ""
                    sentTo = nil
                }
                .buttonStyle(ChipButtonStyle())
            }
            if resentConfirmation {
                AccountInlineMessage(text: "A new code is on its way.", kind: .info)
            }
        }
        .onAppear { focus = .code }
    }

    private func send() {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            if await sync.sendEmailCode(to: address) {
                sentTo = address
            }
        }
    }

    private func resend() {
        guard let sentTo else { return }
        resentConfirmation = false
        Task {
            if await sync.sendEmailCode(to: sentTo) {
                code = ""
                resentConfirmation = true
            }
        }
    }

    private func verify() {
        guard let sentTo, SyncEmailCode.isComplete(code), !sync.isBusy else { return }
        Task { _ = await sync.verifyEmailCode(code, email: sentTo) }
    }
}

/// A small inline note (never steals focus). Errors stay until the next action.
struct AccountInlineMessage: View {
    enum Kind { case info, warning, success }
    var text: String
    var kind: Kind

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: LeafySpacing.s) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(.lfCallout)
                .foregroundStyle(Color.lfInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch kind {
        case .info: return "info.circle"
        case .warning: return "exclamationmark.triangle"
        case .success: return "checkmark.circle"
        }
    }

    private var tint: Color {
        switch kind {
        case .info: return .lfInfo
        case .warning: return .lfWarn
        case .success: return .lfAccent
        }
    }
}

extension View {
    /// Tonal text field: surface-3, 12 pt radius, 48 pt tall.
    func accountFieldStyle() -> some View {
        padding(.horizontal, LeafySpacing.m)
            .frame(minHeight: 48)
            .background(Color.lfSurface3, in: RoundedRectangle(cornerRadius: LeafyRadius.control, style: .continuous))
            .foregroundStyle(Color.lfInk)
    }
}
