import AuthenticationServices
import SwiftUI
import UIKit

struct AccountView: View {
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var sync: SyncManager
    @EnvironmentObject private var sessionManager: SleepSessionManager
    @Environment(\.colorScheme) private var scheme
    @Environment(\.barClearance) private var barClearance

    @State private var appleError: String?
    @State private var appleNonce: String?
    @State private var linkSuccess = false
    @State private var showLogoutConfirm = false
    @State private var showDeleteConfirm = false
    @State private var showSignIn = false

    private var accountTitle: String {
        if let email = auth.user?.email { return email }
        if auth.isOffline, let email = auth.lastKnownEmail {
            return "Offline — signed in as \(email)"
        }
        return "This iPhone only"
    }

    private var showsLinkCard: Bool {
        auth.user != nil && auth.user?.appleLinked == false
    }

    var body: some View {
        ZStack {
            AppBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    profileCard
                    syncCard
                    serverCard
                    if showsLinkCard { linkAppleCard }
                    sessionCard
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.l)
                .padding(.bottom, barClearance + Space.s)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.indigo)
        .confirmationDialog(
            "Sign out on this iPhone?",
            isPresented: $showLogoutConfirm,
            titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive) {
                Task { await auth.logout() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Recording, analysis and history keep working on this iPhone.")
        }
        .confirmationDialog(
            "Delete your account?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Account", role: .destructive) {
                Task { await auth.deleteAccount() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes your account. Recordings on this iPhone stay.")
        }
        .sheet(isPresented: $showSignIn) {
            LoginView(isPresentedAsSheet: true)
                .environmentObject(auth)
        }
    }

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Profile")
            Text(accountTitle)
                .font(TypeScale.section.font)
                .fixedSize(horizontal: false, vertical: true)
            Text(auth.user == nil
                 ? "No account"
                 : (auth.user?.appleLinked == true ? "Apple Account linked" : "Apple Account not linked"))
                .font(TypeScale.caption.font)
                .foregroundStyle(.secondary)
            if auth.user != nil && auth.user?.hasPassword == false {
                Text("This account signs in with Apple only.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
            }
            if auth.user == nil, auth.isOffline {
                Text("Recording, analysis and history stay on this iPhone. Night sync is off while you are offline. Sign in to sync completed nights.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if auth.user != nil {
                Text("AI analysis runs on your server while you are signed in.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if auth.isOffline {
                Text("AI analysis uses the provider configured on this iPhone.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: Space.xl)
    }

    private var syncCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Sync")
            if let lastSync = sync.lastSyncAt {
                Text("Last sync \(lastSync.formatted(date: .abbreviated, time: .shortened))")
                    .font(TypeScale.body.font)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Uploaded \(sync.uploadedCount) · Downloaded \(sync.downloadedCount)")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
            } else {
                Text("Not synced yet")
                    .font(TypeScale.body.font)
            }
            if sync.conflictCount > 0 {
                Text("\(sync.conflictCount) night\(sync.conflictCount == 1 ? "" : "s") needs attention: the server has a newer copy.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.ink(.coralText, scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = sync.errorMessage {
                Text(message)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.ink(.coralText, scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Error: \(message)")
            }
            Button {
                Task { await sync.syncNow(auth: auth, sessionManager: sessionManager) }
            } label: {
                HStack(spacing: Space.s) {
                    if sync.isSyncing { ProgressView() }
                    Text(sync.isSyncing ? "Syncing…" : "Sync Now")
                }
            }
            .buttonStyle(SoftButtonStyle())
            .disabled(!auth.isAuthenticated || auth.isOffline || sync.isSyncing)
            .frame(minHeight: 44)
            .accessibilityHint("Uploads completed nights and downloads missing ones")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: Space.xl)
    }

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Server")
            ServerSettingsView(onSaved: {
                if KeychainHelper.loadAuthSession() != nil {
                    Task { await auth.logout() }
                }
            })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: Space.xl)
    }

    private var linkAppleCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Linked Accounts")
            SignInWithAppleButton(.continue) { request in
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

            if let message = appleError ?? auth.errorMessage {
                Text(message)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.ink(.coralText, scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Error: \(message)")
            }
            if linkSuccess {
                Text("Apple Account linked.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.mintText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: Space.xl)
        .onChange(of: auth.user?.appleLinked) { _, linked in
            if linked == true {
                linkSuccess = true
                UIAccessibility.post(notification: .announcement, argument: "Apple Account linked.")
            }
        }
    }

    private var sessionCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Session")
            if auth.user != nil {
                Button(role: .destructive) {
                    showLogoutConfirm = true
                } label: {
                    Text("Sign Out")
                        .foregroundStyle(Theme.ink(.coralText, scheme))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 44)
                .accessibilityHint("Signs out on this iPhone. Local recordings stay.")

                Text("After signing out, recording, analysis and history keep working on this iPhone.")
                    .font(TypeScale.caption.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Text("Delete Account")
                        .foregroundStyle(Theme.ink(.coralText, scheme))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 44)
                .accessibilityHint("Deletes your account")
            } else {
                Button {
                    showSignIn = true
                } label: {
                    Text("Sign In")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 44)
                .accessibilityHint("Signs in to sync completed nights")
            }

            if !showsLinkCard, let message = auth.errorMessage {
                Text(message)
                    .font(TypeScale.caption.font)
                    .foregroundStyle(Theme.ink(.coralText, scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Error: \(message)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: Space.xl)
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
            Task { await auth.linkApple(identityToken: token, nonce: rawNonce) }
        case .failure(let error):
            appleNonce = nil
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            appleError = "Apple linking did not finish. Try again."
        }
    }
}
