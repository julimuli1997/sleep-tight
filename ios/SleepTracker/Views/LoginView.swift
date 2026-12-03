import AuthenticationServices
import SwiftUI

struct LoginView: View {
    /// Set when the sheet is opened from Settings → Create Account.
    var opensSignup: Bool = false
    /// Presented over Settings, so it needs its own close affordance.
    var isPresentedAsSheet: Bool = false

    @EnvironmentObject private var auth: AuthStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var password = ""
    @State private var isPasswordVisible = false
    @State private var appleError: String?
    @State private var appleAttempted = false
    @State private var appleNonce: String?
    @State private var showServerSettings = false
    @State private var showForgotPassword = false
    @State private var signupPresented = false

    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case email
        case password
    }

    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
            && !auth.isWorking
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: Space.xl) {
                        header
                        formCard
                        appleCard
                        offlineCard
                        signupLink
                    }
                    .padding(.horizontal, Space.l)
                    .padding(.top, Space.xxl)
                    .padding(.bottom, Space.xl)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isPresentedAsSheet {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showServerSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Server settings")
                }
            }
            .sheet(isPresented: $showServerSettings) {
                NavigationStack {
                    ZStack {
                        AppBackground()
                        ScrollView {
                            ServerSettingsView()
                                .padding(.horizontal, Space.l)
                                .padding(.top, Space.l)
                        }
                    }
                    .navigationTitle("Server")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showServerSettings = false }
                        }
                    }
                }
                .tint(Theme.indigo)
            }
            .sheet(isPresented: $showForgotPassword) {
                ForgotPasswordView(prefill: email)
                    .environmentObject(auth)
            }
            .navigationDestination(isPresented: $signupPresented) {
                SignupView()
            }
        }
        .tint(Theme.indigo)
        .onAppear {
            if opensSignup { signupPresented = true }
        }
        .onChange(of: auth.isAuthenticated) { _, signedIn in
            if signedIn { dismiss() }
        }
        .onChange(of: auth.isOffline) { _, offline in
            if offline { dismiss() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Sleep Tight")
                .font(TypeScale.display.font)
                .tracking(TypeScale.display.tracking)
            Text("Sign in to sync completed nights across your devices. Recording, analysis and history stay on this iPhone.")
                .font(TypeScale.body.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            fieldLabel("Email")
            field(isFocused: focusedField == .email) {
                TextField("you@example.com", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focusedField, equals: .email)
                    .onSubmit { focusedField = .password }
                    .accessibilityLabel("Email")
            }
            .disabled(auth.isWorking)

            fieldLabel("Password")
            passwordField
                .disabled(auth.isWorking)

            if !appleAttempted, let message = auth.errorMessage {
                Text(message)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.ink(.coralText, scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Error: \(message)")
            }

            Button {
                showForgotPassword = true
            } label: {
                Text("Forgot password?")
                    .font(TypeScale.caption.font)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.ink(.indigo, scheme))
            .accessibilityHint("Requests a password reset link by email")

            Button {
                submit()
            } label: {
                HStack(spacing: Space.s) {
                    if auth.isWorking {
                        ProgressView()
                            .tint(Theme.cream)
                    }
                    Text(auth.isWorking ? "Signing In…" : "Sign In")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canSubmit)
            .accessibilityHint("Signs in to your account")
        }
        .card(padding: Space.xl)
    }

    private var passwordField: some View {
        HStack(spacing: Space.xs) {
            Group {
                if isPasswordVisible {
                    TextField("Password", text: $password)
                } else {
                    SecureField("Password", text: $password)
                }
            }
            .textContentType(.password)
            .submitLabel(.go)
            .focused($focusedField, equals: .password)
            .onSubmit { if canSubmit { submit() } }
            .accessibilityLabel("Password")

            Button {
                isPasswordVisible.toggle()
            } label: {
                Image(systemName: isPasswordVisible ? "eye.slash" : "eye")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(isPasswordVisible ? "Hide password" : "Show password")
        }
        .font(TypeScale.body.font)
        .padding(.leading, Space.m)
        .frame(minHeight: 44)
        .background {
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .fill(Theme.fieldFill(scheme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .strokeBorder(
                    focusedField == .password ? Theme.ink(.indigo, scheme) : Theme.fieldBorder(scheme),
                    lineWidth: focusedField == .password ? 2 : 1
                )
        }
    }

    private var appleCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Apple")
            SignInWithAppleButton(.signIn) { request in
                let raw = AppleNonce.make()
                appleNonce = raw
                request.nonce = AppleNonce.hashed(raw)
                request.requestedScopes = [.email, .fullName]
            } onCompletion: { result in
                handleApple(result)
            }
            .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
            .frame(minHeight: 50)
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
            .disabled(auth.isWorking)

            if let message = appleError ?? (appleAttempted ? auth.errorMessage : nil) {
                Text(message)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.ink(.coralText, scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Error: \(message)")
            }
        }
        .card(padding: Space.xl)
    }

    private var offlineCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "On this iPhone")
            Button {
                auth.continueOffline()
                dismiss()
            } label: {
                Text("Continue without an account")
            }
            .buttonStyle(SoftButtonStyle())
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHint("Uses the app without an account. You can sign in later in Settings.")
        }
        .card(padding: Space.xl)
    }

    private var signupLink: some View {
        Button {
            signupPresented = true
        } label: {
            HStack(spacing: Space.xs) {
                Text("New here?")
                    .foregroundStyle(.secondary)
                Text("Create Account")
                    .foregroundStyle(Theme.ink(.indigo, scheme))
                    .fontWeight(.semibold)
            }
            .font(TypeScale.body.font)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Create Account")
        }
        .buttonStyle(.plain)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(TypeScale.caption.font.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    private func field<Content: View>(isFocused: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .font(TypeScale.body.font)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .frame(minHeight: 44)
            .background {
                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .fill(Theme.fieldFill(scheme))
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .strokeBorder(
                        isFocused ? Theme.ink(.indigo, scheme) : Theme.fieldBorder(scheme),
                        lineWidth: isFocused ? 2 : 1
                    )
            }
    }

    private func submit() {
        guard canSubmit else { return }
        appleAttempted = false
        focusedField = nil
        Task { await auth.login(email: email, password: password) }
    }

    private func handleApple(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            defer { appleNonce = nil }
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let data = credential.identityToken,
                  let token = String(data: data, encoding: .utf8),
                  let rawNonce = appleNonce
            else {
                appleError = "Apple did not return a usable token. Try again."
                return
            }
            appleError = nil
            appleAttempted = true
            Task { await auth.signInWithApple(identityToken: token, nonce: rawNonce) }
        case .failure(let error):
            appleNonce = nil
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            appleError = "Apple sign-in did not finish. Try again."
        }
    }
}

/// Shared by Login (sheet) and Account (card). Saves only when the address is
/// valid and changed; the caller decides whether a change signs the user out.
struct ServerSettingsView: View {
    var onSaved: (() -> Void)?

    @EnvironmentObject private var auth: AuthStore
    @Environment(\.colorScheme) private var scheme
    @State private var serverURL = ServerConfig.baseURLString
    @State private var message: String?
    @State private var isError = false

    private var validation: String? { ServerConfig.validationMessage(for: serverURL) }
    private var unchanged: Bool {
        serverURL.trimmingCharacters(in: .whitespacesAndNewlines) == ServerConfig.baseURLString
    }
    private var hasSession: Bool {
        auth.isAuthenticated || KeychainHelper.loadAuthSession() != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Server address")
                .font(TypeScale.caption.font.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField("https://api.example.com", text: $serverURL)
                .font(TypeScale.body.font)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s)
                .frame(minHeight: 44)
                .background {
                    RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                        .fill(Theme.fieldFill(scheme))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                        .strokeBorder(Theme.fieldBorder(scheme), lineWidth: 1)
                }
                .accessibilityLabel("Server address")

            if let validation {
                Text(validation)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.ink(.coralText, scheme))
                    .fixedSize(horizontal: false, vertical: true)
            } else if let message {
                Text(message)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(isError ? Theme.ink(.coralText, scheme) : Theme.mintText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("https anywhere. http is limited to localhost and 127.0.0.1.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                save()
            } label: {
                Text("Save Server Address")
            }
            .buttonStyle(SoftButtonStyle())
            .disabled(unchanged || validation != nil)
            .frame(minHeight: 44)

            if hasSession {
                Text("Changing the server signs you out on this iPhone.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.ink(.coralText, scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func save() {
        do {
            try ServerConfig.save(serverURL)
            serverURL = ServerConfig.baseURLString
            message = "Saved."
            isError = false
            onSaved?()
        } catch {
            message = error.localizedDescription
            isError = true
        }
    }
}
