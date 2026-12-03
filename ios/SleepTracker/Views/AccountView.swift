import AuthenticationServices
import SwiftUI

struct AccountView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.colorScheme) private var scheme

    @State private var serverURL = ServerConfig.baseURLString
    @State private var serverMessage: String?
    @State private var serverMessageIsError = false
    @State private var appleError: String?

    private var accountTitle: String {
        auth.user?.email ?? (auth.isOffline ? "Offline / Not signed in" : "Not signed in")
    }

    var body: some View {
        ZStack {
            AppBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    profileCard
                    serverCard
                    if auth.user != nil && auth.user?.appleLinked == false {
                        linkAppleCard
                    }
                    sessionCard
                    Text("Recording works offline and stays on this iPhone. Signing in enables sync and history across devices.")
                        .font(TypeScale.caption.font)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.l)
                .padding(.bottom, Space.xl)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.indigo)
    }

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Profile")
            Text(accountTitle)
                .font(TypeScale.section.font)
                .fixedSize(horizontal: false, vertical: true)
            Text(auth.user == nil ? "No account" : (auth.user?.appleLinked == true ? "Apple ID linked" : "Apple ID not linked"))
                .font(TypeScale.caption.font)
                .foregroundStyle(.secondary)
            if auth.user != nil && auth.user?.hasPassword == false {
                Text("This account signs in with Apple only.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: Space.xl)
    }

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Server")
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
                        .strokeBorder(Theme.hairline(scheme), lineWidth: 1)
                }
                .accessibilityLabel("Server address")

            Button {
                saveServer()
            } label: {
                Text("Save Server Address")
            }
            .buttonStyle(SoftButtonStyle())
            .frame(minHeight: 44)

            if let serverMessage {
                Text(serverMessage)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(serverMessageIsError
                                     ? Theme.ink(.coralText, scheme)
                                     : Theme.ink(.mint, scheme))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("https anywhere. http is limited to localhost and 127.0.0.1.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: Space.xl)
    }

    private var linkAppleCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Linked Accounts")
            if let appleError {
                Text(appleError)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.ink(.coralText, scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            SignInWithAppleButton(.continue) { request in
                request.requestedScopes = [.email, .fullName]
            } onCompletion: { result in
                handleApple(result)
            }
            .signInWithAppleButtonStyle(.black)
            .frame(height: 50)
            .clipShape(RoundedRectangle(cornerRadius: Theme.innerRadius, style: .continuous))
            .accessibilityLabel("Link Apple ID")
            .disabled(auth.isWorking)
        }
        .card(padding: Space.xl)
    }

    private var sessionCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Session")
            Button(role: .destructive) {
                Task { await auth.logout() }
            } label: {
                Text(auth.user == nil && auth.isOffline ? "Leave Offline Mode" : "Log Out")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 44)
            .accessibilityHint(auth.user == nil && auth.isOffline
                               ? "Returns to the sign-in screen"
                               : "Signs out on this iPhone")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: Space.xl)
    }

    private func saveServer() {
        do {
            try ServerConfig.save(serverURL)
            serverURL = ServerConfig.baseURLString
            serverMessage = "Saved. New requests use this address."
            serverMessageIsError = false
        } catch {
            serverMessage = error.localizedDescription
            serverMessageIsError = true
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
            Task { await auth.linkApple(identityToken: token) }
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            appleError = "Apple linking did not finish. Try again."
        }
    }
}
