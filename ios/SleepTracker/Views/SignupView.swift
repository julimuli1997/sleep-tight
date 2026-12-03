import SwiftUI

struct SignupView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    @State private var email = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var validationMessage: String?

    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
            && !confirmation.isEmpty
            && !auth.isWorking
    }

    var body: some View {
        ZStack {
            AppBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text("Create an account")
                            .font(TypeScale.section.font)
                        Text("Use at least 8 characters with an uppercase letter, a lowercase letter and a number.")
                            .font(TypeScale.body.font)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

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
                                .textContentType(.newPassword)
                                .accessibilityLabel("Password")
                        }
                        field {
                            SecureField("Confirm password", text: $confirmation)
                                .textContentType(.newPassword)
                                .accessibilityLabel("Confirm password")
                        }

                        if let message = validationMessage ?? auth.errorMessage {
                            Text(message)
                                .font(TypeScale.caption.font)
                                .foregroundStyle(Theme.ink(.coralText, scheme))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel("Error: \(message)")
                        }

                        Button {
                            submit()
                        } label: {
                            Text(auth.isWorking ? "Creating Account…" : "Create Account")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!canSubmit)
                        .accessibilityHint("Creates your Sleep Tight account")
                    }
                    .card(padding: Space.xl)

                    Text("Your recordings stay on this iPhone until you choose to sync. Apple ID linking is available later from Settings.")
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
        .navigationTitle("Sign Up")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.indigo)
    }

    private func submit() {
        validationMessage = nil
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("@"), trimmed.contains(".") else {
            validationMessage = "Enter a valid email address."
            return
        }
        if let problem = passwordProblem(password) {
            validationMessage = problem
            return
        }
        guard password == confirmation else {
            validationMessage = "The passwords do not match."
            return
        }
        Task { await auth.signup(email: trimmed, password: password) }
    }

    /// Mirrors the server's policy so the user sees the reason without a round trip.
    private func passwordProblem(_ password: String) -> String? {
        if password.count < 8 { return "Use at least 8 characters." }
        if password.range(of: "[A-Z]", options: .regularExpression) == nil {
            return "Add an uppercase letter."
        }
        if password.range(of: "[a-z]", options: .regularExpression) == nil {
            return "Add a lowercase letter."
        }
        if password.range(of: "[0-9]", options: .regularExpression) == nil {
            return "Add a number."
        }
        return nil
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
}
