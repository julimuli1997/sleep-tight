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

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    Image(systemName: "moon.stars.fill").font(.system(size: 60)).foregroundStyle(.indigo.gradient)
                    Text("Sleep Tracker").font(.largeTitle.bold())
                    Text("Monitor your sleep, analyze your nights").font(.subheadline).foregroundStyle(.secondary)
                }.padding(.top, 20)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Backend URL").font(.caption).foregroundStyle(.secondary)
                    TextField("https://your-host.tailnet.ts.net", text: $apiURL).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
                .onAppear { if apiURL.isEmpty { apiURL = apiClient.apiBaseURL } }

                VStack(spacing: 12) {
                    TextField("Username", text: $username).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if isRegistering {
                        TextField("Email", text: $email).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.emailAddress)
                    }
                    SecureField("Password", text: $password).textFieldStyle(.roundedBorder)
                }

                if let error = error { Text(error).font(.caption).foregroundStyle(.red) }

                Button { Task { await submit() } } label: {
                    HStack { if isLoading { ProgressView().tint(.white) }; Text(isRegistering ? "Register" : "Login") }
                    .frame(maxWidth: .infinity).padding(.vertical, 14).background(.indigo).foregroundStyle(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(isLoading || username.isEmpty || password.isEmpty || (isRegistering && email.isEmpty))

                Button(isRegistering ? "Already have an account? Login" : "Need an account? Register") { withAnimation { isRegistering.toggle() }; error = nil }.font(.footnote).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 24).navigationBarHidden(true)
        }
    }

    private func submit() async {
        isLoading = true
        error = nil
        apiClient.updateAPIURL(apiURL)
        do {
            if isRegistering { try await apiClient.register(username: username, email: email, password: password) }
            else { try await apiClient.login(username: username, password: password) }
        } catch APIError.invalidCredentials { self.error = "Invalid username or password" }
        catch { self.error = "Connection failed: \(error.localizedDescription)" }
        isLoading = false
    }
}
