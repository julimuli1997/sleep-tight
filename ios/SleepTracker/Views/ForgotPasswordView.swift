import SwiftUI

struct ForgotPasswordView: View {
    var prefill: String = ""

    @EnvironmentObject private var auth: AuthStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    @State private var email: String
    @State private var isSending = false
    @State private var sent = false
    @FocusState private var focused: Bool

    init(prefill: String = "") {
        self.prefill = prefill
        _email = State(initialValue: prefill)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: Space.xl) {
                        VStack(alignment: .leading, spacing: Space.s) {
                            Text("Forgot Password")
                                .font(TypeScale.section.font)
                            Text("Enter your email and we will send a reset link if an account exists. This answer is the same whether or not the address is registered.")
                                .font(TypeScale.body.font)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        VStack(alignment: .leading, spacing: Space.m) {
                            Text("Email")
                                .font(TypeScale.caption.font.weight(.semibold))
                                .foregroundStyle(.secondary)

                            TextField("you@example.com", text: $email)
                                .font(TypeScale.body.font)
                                .textContentType(.emailAddress)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.send)
                                .focused($focused)
                                .onSubmit { send() }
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
                                .accessibilityLabel("Email")

                            if let message = auth.errorMessage {
                                Text(message)
                                    .font(TypeScale.caption.font)
                                    .foregroundStyle(Theme.ink(.coralText, scheme))
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            if sent {
                                Text("If an account exists for that email, a reset link is on its way.")
                                    .font(TypeScale.body.font)
                                    .foregroundStyle(Theme.mintText)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityLabel("Reset link requested")
                            }

                            Button {
                                send()
                            } label: {
                                HStack(spacing: Space.s) {
                                    if isSending { ProgressView().tint(Theme.cream) }
                                    Text(isSending ? "Sending…" : "Send Reset Link")
                                }
                            }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(!canSend)
                        }
                        .card(padding: Space.xl)
                    }
                    .padding(.horizontal, Space.l)
                    .padding(.top, Space.l)
                    .padding(.bottom, Space.xl)
                }
            }
            .navigationTitle("Reset Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(Theme.indigo)
        .onAppear { focused = true }
    }

    private var canSend: Bool {
        !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending
    }

    private func send() {
        guard canSend else { return }
        focused = false
        isSending = true
        sent = false
        Task {
            let ok = await auth.requestPasswordReset(email: email)
            isSending = false
            sent = ok
        }
    }
}
