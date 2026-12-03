import SwiftUI

struct SignupView: View {
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.colorScheme) private var scheme

    @State private var email = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var passwordVisible = false
    @State private var confirmationVisible = false
    @State private var validationMessage: String?

    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case email
        case password
        case confirmation
    }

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
                    Text("Use at least 8 characters with an uppercase letter, a lowercase letter and a number.")
                        .font(TypeScale.body.font)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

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
                        secureField(
                            "Password",
                            text: $password,
                            isVisible: $passwordVisible,
                            field: .password,
                            submit: .next
                        ) {
                            focusedField = .confirmation
                        }
                        .accessibilityLabel("Password")
                        .disabled(auth.isWorking)

                        fieldLabel("Confirm password")
                        secureField(
                            "Confirm password",
                            text: $confirmation,
                            isVisible: $confirmationVisible,
                            field: .confirmation,
                            submit: .go
                        ) {
                            submit()
                        }
                        .accessibilityLabel("Confirm password")
                        .disabled(auth.isWorking)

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
                            HStack(spacing: Space.s) {
                                if auth.isWorking {
                                    ProgressView()
                                        .tint(Theme.cream)
                                }
                                Text(auth.isWorking ? "Creating Account…" : "Create Account")
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!canSubmit)
                        .accessibilityHint("Creates your account")
                    }
                    .card(padding: Space.xl)
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.xxl)
                .padding(.bottom, Space.xl)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("Create Account")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.indigo)
    }

    private func submit() {
        validationMessage = nil
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("@"), trimmed.contains(".") else {
            validationMessage = "Enter a valid email address."
            focusedField = .email
            return
        }
        if let problem = passwordProblem(password) {
            validationMessage = problem
            focusedField = .password
            return
        }
        guard password == confirmation else {
            validationMessage = "The passwords do not match."
            focusedField = .confirmation
            return
        }
        focusedField = nil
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

    private func secureField(
        _ title: String,
        text: Binding<String>,
        isVisible: Binding<Bool>,
        field: Field,
        submit: SubmitLabel,
        onSubmit: @escaping () -> Void
    ) -> some View {
        let focused = focusedField == field
        return HStack(spacing: Space.xs) {
            Group {
                if isVisible.wrappedValue {
                    TextField(title, text: text)
                } else {
                    SecureField(title, text: text)
                }
            }
            .textContentType(.newPassword)
            .submitLabel(submit)
            .focused($focusedField, equals: field)
            .onSubmit(onSubmit)

            Button {
                isVisible.wrappedValue.toggle()
            } label: {
                Image(systemName: isVisible.wrappedValue ? "eye.slash" : "eye")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(isVisible.wrappedValue ? "Hide password" : "Show password")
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
                    focused ? Theme.ink(.indigo, scheme) : Theme.fieldBorder(scheme),
                    lineWidth: focused ? 2 : 1
                )
        }
    }
}
