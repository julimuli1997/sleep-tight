import SwiftUI

struct LoginView: View {
    @EnvironmentObject var apiClient: APIClient

    @State private var isRegistering = false
    @State private var username = ""
    @State private var email = ""
    @State private var password = ""
    @State private var apiURL = ""
    @State private var error: String?
    @State private var isLoading = false
    @State private var showServer = false
    @FocusState private var focus: Field?

    private enum Field { case username, email, password }

    var body: some View {
        ZStack {
            AppBackground()

            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 26) {
                        hero

                        VStack(spacing: 14) {
                            SegmentedToggle(isSecond: $isRegistering,
                                            first: "Login",
                                            second: "Register")
                                .onChange(of: isRegistering) { _, _ in error = nil }

                            FieldRow(icon: "person", placeholder: "Username", text: $username,
                                     contentType: .username)
                                .focused($focus, equals: .username)
                                .submitLabel(.next)
                                .onSubmit { focus = isRegistering ? .email : .password }

                            if isRegistering {
                                FieldRow(icon: "envelope", placeholder: "Email", text: $email,
                                         keyboard: .emailAddress, contentType: .emailAddress)
                                    .focused($focus, equals: .email)
                                    .submitLabel(.next)
                                    .onSubmit { focus = .password }
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }

                            FieldRow(icon: "lock", placeholder: "Password", text: $password,
                                     isSecure: true, contentType: .password)
                                .focused($focus, equals: .password)
                                .submitLabel(.go)
                                .onSubmit { if canSubmit { Task { await submit() } } }

                            if let error {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: "exclamationmark.circle.fill")
                                    Text(error).fixedSize(horizontal: false, vertical: true)
                                }
                                .font(.footnote)
                                .foregroundStyle(Theme.coral)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .transition(.opacity)
                            }

                            Button {
                                Task { await submit() }
                            } label: {
                                HStack(spacing: 10) {
                                    if isLoading { ProgressView().tint(.white) }
                                    Text(isRegistering ? "Create account" : "Sign in")
                                }
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(!canSubmit || isLoading)
                            .padding(.top, 4)
                        }
                        .padding(20)
                        .background {
                            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                                .fill(Theme.surface(colorScheme))
                                .shadow(color: Theme.shadow(colorScheme), radius: 24, y: 12)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                                .strokeBorder(Theme.hairline(colorScheme), lineWidth: 1)
                        }
                        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: isRegistering)

                        serverRow
                        privacyNote

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 28)
                    .padding(.bottom, 24)
                    .frame(minHeight: proxy.size.height, alignment: .center)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .onAppear { if apiURL.isEmpty { apiURL = apiClient.apiBaseURL } }
    }

    @Environment(\.colorScheme) private var colorScheme

    // MARK: - Pieces

    private var hero: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Theme.violet.opacity(0.32), Theme.violet.opacity(0)],
                                         center: .center, startRadius: 4, endRadius: 70))
                    .frame(width: 150, height: 150)

                Image(systemName: "moon.stars.fill")
                    .font(.system(size: 58))
                    .foregroundStyle(Theme.accent)
                    .shadow(color: Theme.indigo.opacity(0.35), radius: 16, y: 6)
            }
            .frame(height: 96)

            VStack(spacing: 6) {
                Text("Sleep Tight")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                Text("Understand your nights, one sound at a time")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// The backend address is configuration, not a first-run decision: it lives
    /// behind a disclosure instead of occupying the most valuable row on screen.
    private var serverRow: some View {
        VStack(spacing: 12) {
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { showServer.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 20)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Server").font(.caption).foregroundStyle(.secondary)
                        Text(hostLabel)
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(showServer ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showServer {
                FieldRow(icon: "link", placeholder: "https://your-server", text: $apiURL,
                         keyboard: .URL, contentType: .URL)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface(colorScheme).opacity(colorScheme == .dark ? 1 : 0.6))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.hairline(colorScheme), lineWidth: 1)
        }
        .padding(.horizontal, 4)
    }

    private var privacyNote: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.shield")
            Text("Recordings and analysis stay on your own server.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }

    // MARK: - Logic

    private var hostLabel: String {
        guard let host = URL(string: apiURL)?.host, !host.isEmpty else {
            return apiURL.isEmpty ? "Not set" : apiURL
        }
        return host
    }

    private var canSubmit: Bool {
        !username.isEmpty && !password.isEmpty && (!isRegistering || !email.isEmpty)
    }

    private func submit() async {
        isLoading = true
        error = nil
        apiClient.updateAPIURL(apiURL)
        do {
            if isRegistering {
                try await apiClient.register(username: username, email: email, password: password)
            } else {
                try await apiClient.login(username: username, password: password)
            }
        } catch APIError.invalidCredentials {
            self.error = "Invalid username or password"
        } catch {
            self.error = "Connection failed: \(error.localizedDescription)"
        }
        isLoading = false
    }
}
