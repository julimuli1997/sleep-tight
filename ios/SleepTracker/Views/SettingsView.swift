import SwiftUI

/// Local settings only. The backend's URL field and the account section are gone
/// with the backend: the app has no server to point at and no account to hold.
struct SettingsView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The appearance row's storage. `AppAppearance.storageKey` is the only spelling of
    /// the key; `AppearanceScope` at the app root reads the same one, so the pick and the
    /// window can never disagree. The raw `String` (not a `Codable` blob) is what makes
    /// `-app.appearance dark` work as a launch argument.
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw = AppAppearance.system.rawValue

    /// The whole settings surface of the feature: one switch.
    private var armingToggle: Binding<Bool> {
        Binding(
            get: { sessionManager.armingEnabled },
            set: { on in
                var updated = sessionManager.policy
                updated.mode = on ? .scheduled : .manual
                sessionManager.applyPolicy(updated)
            }
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                Form {
                    Section {
                        identity
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 10, trailing: 20))
                    }

                    Section {
                        Toggle("Scheduled nights", isOn: armingToggle)
                    } header: {
                        SectionLabel(text: "Recording")
                    } footer: {
                        Text(sessionManager.armingEnabled
                             ? "Pick the window with the star on the Sleep tab. Off: tapping the moon records immediately."
                             : "Off: tapping the moon starts recording immediately, exactly as before.")
                    }
                    .formSurface()

                    Section {
                        NavigationLink {
                            AISettingsView()
                        } label: {
                            LabeledContent("AI Model", value: providerSummary)
                        }
                    } header: {
                        SectionLabel(text: "Analysis")
                    } footer: {
                        Text("A night is analysed on request from the Sleep tab. Only a text payload leaves this iPhone — never the audio.")
                    }
                    .formSurface()

                    // Between "what the night records" and "what the app is": the two
                    // sections above change the recording, this one changes only the
                    // drawing, so it sits next to About rather than above the switch that
                    // can cost a night.
                    Section {
                        Picker("Appearance", selection: AppAppearance.binding(from: $appearanceRaw)) {
                            ForEach(AppAppearance.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .accessibilityLabel("Appearance")
                        .accessibilityHint("Switches the whole app to that appearance immediately.")
                    } header: {
                        SectionLabel(text: "Appearance")
                    } footer: {
                        Text("System follows your iPhone. Light and Dark keep Sleep Tight in that appearance, whatever your iPhone is set to.")
                    }
                    .formSurface()

                    Section {
                        LabeledContent("Audio detection", value: "Event-based")
                        LabeledContent("Sample rate", value: "16 kHz mono")
                        LabeledContent("Clip duration", value: "30s per event")
                        LabeledContent("Where it stays", value: "This iPhone")
                    } header: {
                        SectionLabel(text: "About")
                    }
                    .formSurface()
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .tint(Theme.indigo)
        }
    }

    /// "Not configured" is worth saying out loud: without a key every analysis fails
    /// with the same message, and the reason belongs one tap away from where it is set.
    private var providerSummary: String {
        let config = LocalSettings.config()
        guard config.hasKey else { return "Not configured" }
        return "\(config.provider) · \(config.model)"
    }

    /// The identity row, stacked at accessibility sizes.
    ///
    /// It was an `HStack` of icon + title + subtitle + `Spacer` + version. At AX5 on a
    /// 320-pt column the three text runs got ~30 pt each and SwiftUI broke them to one
    /// character per line — "Sl / ee / p / Tig / ht" next to "0.4. / 1 / (9)". The same
    /// fault `SessionRowView` was fixed for; this row was missed in that pass and is
    /// fixed the same way: stack, and give the version its own line.
    private var identity: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Icon above the text, not beside it: at AX5 on a 320-pt column the
                // 52-pt mark plus its spacing leaves ~214 pt for the wordmark, and
                // "On-device sleep analysis" then truncates mid-word at three lines.
                // Above it, the text has the full 280 pt.
                VStack(alignment: .leading, spacing: 10) {
                    identityMark
                    identityWordmark(wraps: true)
                    version
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 14) {
                    identityMark
                    identityWordmark(wraps: false)
                    Spacer(minLength: 8)
                    version
                }
            }
        }
    }

    private var identityMark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                .fill(Theme.accent)
                .frame(width: 52, height: 52)
                .shadow(color: Theme.indigo.opacity(0.30), radius: 12, y: 5)
            Image(systemName: "moon.fill")
                .font(.system(size: 24))
                .foregroundStyle(Theme.cream)
                .offset(x: -1)
        }
        .accessibilityHidden(true)
    }

    /// Two runs that may wrap as text, never one character per line: `fixedSize` on the
    /// vertical axis is what gives them the full width instead of the leftover sliver.
    private func identityWordmark(wraps: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Sleep Tight")
                .font(.system(.headline, design: .rounded))
                .lineLimit(wraps ? 2 : 1)
                .fixedSize(horizontal: false, vertical: true)
            Text("On-device sleep analysis")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(wraps ? 3 : 1)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var version: some View {
        Text(AppVersion.display)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.tertiary)
    }
}
