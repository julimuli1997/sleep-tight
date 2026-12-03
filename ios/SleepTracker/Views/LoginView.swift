import AuthenticationServices
import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.colorScheme) private var scheme

    @State private var email = ""
    @State private var password = ""
    @State private var appleError: String?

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

                        VStack(alignment: .leading, spacing: Space.m) {
                            SectionLabel(text: "Email")
                            field {
                                TextField("you@example.com", text: $email)
                                    .textContentType(.emailAddress)
                                    .keyboardType(.emailAddress)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .accessibilityLabel("Email address")
                            }
                            field {
                                SecureField("Password", text: $password)
                                    .textContentType(.password)
                                    .accessibilityLabel("Password")
                            }
                            if let message = appleError ?? auth.errorMessage {
                                Text(message)
                                    .font(TypeScale.caption.font)
                                    .foregroundStyle(Theme.ink(.coralText, scheme))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityLabel("Error: \(message)")
                            }
                            Button {
                                Task { await auth.login(email: email, password: password) }
                            } label: {
                                Text(auth.isWorking ? "Signing In…" : "Sign In")
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(!canSubmit)
                            .accessibilityHint("Signs in to your Sleep Tight account")
                        }
                        .card(padding: Space.xl)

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
        }
        .tint(Theme.indigo)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Sleep Tight")
                .font(TypeScale.display.font)
                .tracking(TypeScale.display.tracking)
            Text("Sign in to sync nights across your devices. Recording stays on this iPhone and works without an account.")
                .font(TypeScale.body.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var appleCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Apple")
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.email, .fullName]
            } onCompletion: { result in
                handleApple(result)
            }
            .signInWithAppleButtonStyle(.black)
            .frame(height: 50)
            .clipShape(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
            .accessibilityLabel("Sign in with Apple")
            .disabled(auth.isWorking)
        }
    }

    private var offlineCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "On this iPhone")
            Button {
                auth.continueOffline()
            } label: {
                Text("Continue without an account")
            }
            .buttonStyle(SoftButtonStyle())
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 44)
            .accessibilityHint("Uses the app without syncing. You can create an account later in Settings.")
            Text("Recording and analysis work offline. History and sync need a server connection.")
                .font(TypeScale.caption.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .card(padding: Space.xl)
    }

    private var signupLink: some View {
        NavigationLink {
            SignupView()
        } label: {
            HStack(spacing: Space.xs) {
                Text("New here?")
                    .foregroundStyle(.secondary)
                Text("Create an account")
                    .foregroundStyle(Theme.ink(.indigo, scheme))
                    .fontWeight(.semibold)
            }
            .font(TypeScale.body.font)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Create an account")
        }
        .buttonStyle(.plain)
    }

    private func field<Content: View>(@ViewBuilder content: () -> Content) -> some View {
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
                    .strokeBorder(Theme.hairline(scheme), lineWidth: 1)
            }
    }

    private func handleApple(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let data = credential.identityToken,
                  let token = String(data: data, encoding: .utf8)
            else {
                appleError = "Apple did not return an identity token. Try again."
                return
            }
            appleError = nil
            Task { await auth.signInWithApple(identityToken: token) }
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            appleError = "Apple sign-in did not finish. Try again."
        }
    }
}
