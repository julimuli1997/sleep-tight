import SwiftUI

/// The star sheet: the window for tonight, and the alarm that ends it early.
///
/// Everything lives in `ArmingPolicy`, so this view only edits values through
/// `applyPolicy` — no scheduling logic here, and nothing to remember in a second
/// place.
struct ScheduleSheet: View {
    @EnvironmentObject var sessionManager: SleepSessionManager
    @Environment(\.dismiss) private var dismiss

    /// 0 = Monday–Friday, 1 = Saturday–Sunday. Requested per-weekday memory.
    @State private var group = 0

    private var policy: ArmingPolicy { sessionManager.policy }
    private var window: NightWindow { group == 0 ? policy.weekdayWindow : policy.weekendWindow }
    private var isArmed: Bool { sessionManager.armedPlan != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Days", selection: $group) {
                        Text("Mon–Fri").tag(0)
                        Text("Weekend").tag(1)
                    }
                    .pickerStyle(.segmented)

                    DatePicker("From", selection: startBinding, displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: endBinding, displayedComponents: .hourAndMinute)
                } header: {
                    Text("Recording window")
                } footer: {
                    Text("Until is the hard stop: recording ends there even if the alarm was missed or snoozed. From after Until means the window runs past midnight.")
                }

                Section {
                    Toggle("Alarm", isOn: alarmEnabledBinding)
                    if policy.alarmEnabled {
                        DatePicker("Rings at", selection: alarmBinding, displayedComponents: .hourAndMinute)
                    }
                } header: {
                    Text("Wake-up")
                } footer: {
                    Text(policy.alarmEnabled
                         ? "Rings \(policy.alarmLeadMinutes) min before the window closes. Dismissing it stops the night; snoozing does not."
                         : "No alarm: the night runs until the window closes.")
                }

                Section {
                    Button(isArmed ? "Disarm" : "Arm for tonight") {
                        if isArmed {
                            sessionManager.disarm()
                        } else {
                            var updated = policy
                            updated.mode = .scheduled
                            sessionManager.applyPolicy(updated)
                            Task { await sessionManager.armSession() }
                        }
                        dismiss()
                    }
                    .frame(maxWidth: .infinity)
                    .fontWeight(.semibold)
                } footer: {
                    if let plan = sessionManager.armedPlan {
                        Text(preview(plan))
                    } else {
                        Text("Tapping the moon still records immediately — this only schedules tonight.")
                    }
                }
            }
            .navigationTitle("Night window")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func preview(_ plan: NightPlan) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        var text = "Armed: \(plan.window.startLabel)–\(plan.window.endLabel)"
        if let alarm = plan.alarm {
            text += " · alarm \(formatter.string(from: alarm))"
        }
        return text
    }

    // MARK: - Bindings (all of them write through applyPolicy)

    private var startBinding: Binding<Date> {
        binding(hour: window.startHour, minute: window.startMinute) { hour, minute in
            updateWindow { $0.startHour = hour; $0.startMinute = minute }
        }
    }

    private var endBinding: Binding<Date> {
        binding(hour: window.endHour, minute: window.endMinute) { hour, minute in
            updateWindow { $0.endHour = hour; $0.endMinute = minute }
        }
    }

    private var alarmBinding: Binding<Date> {
        Binding(
            get: {
                let end = date(hour: window.endHour, minute: window.endMinute)
                return end.addingTimeInterval(-Double(max(policy.alarmLeadMinutes, 0)) * 60)
            },
            set: { chosen in
                // Stored as a lead before the hard stop, so moving the window moves
                // the alarm with it instead of leaving it behind.
                let end = date(hour: window.endHour, minute: window.endMinute)
                let lead = Int(end.timeIntervalSince(chosen) / 60)
                var updated = policy
                updated.alarmLeadMinutes = min(max(lead, 0), 240)
                sessionManager.applyPolicy(updated)
            }
        )
    }

    private var alarmEnabledBinding: Binding<Bool> {
        Binding(
            get: { policy.alarmEnabled },
            set: { on in
                var updated = policy
                updated.alarmEnabled = on
                sessionManager.applyPolicy(updated)
            }
        )
    }

    private func binding(
        hour: Int,
        minute: Int,
        apply: @escaping (Int, Int) -> Void
    ) -> Binding<Date> {
        Binding(
            get: { date(hour: hour, minute: minute) },
            set: { chosen in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: chosen)
                apply(parts.hour ?? hour, parts.minute ?? minute)
            }
        )
    }

    private func date(hour: Int, minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }

    private func updateWindow(_ mutate: (inout NightWindow) -> Void) {
        var updated = policy
        var target = window
        mutate(&target)
        guard target.isValid else { return }
        if group == 0 {
            updated.weekdayWindow = target
        } else {
            updated.weekendWindow = target
        }
        sessionManager.applyPolicy(updated)
    }
}
