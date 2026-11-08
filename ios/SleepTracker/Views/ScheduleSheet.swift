import SwiftUI

/// The star sheet: the window for tonight, and the alarm that ends it early.
///
/// Everything lives in `ArmingPolicy`, so this view only edits values through
/// `applyPolicy` — no scheduling logic here, and nothing to remember in a second
/// place.
struct ScheduleSheet: View {
    @EnvironmentObject var sessionManager: SleepSessionManager
    @Environment(\.dismiss) private var dismiss

    private var policy: ArmingPolicy { sessionManager.policy }
    private var isArmed: Bool { sessionManager.armedPlan != nil }

    /// The window that actually governs the coming night. Both groups are editable
    /// below, but this is the one that will be used — the sheet used to default to
    /// the weekday group, so editing it while a weekend window applied looked like
    /// the app ignored the change (it kept showing 01:00–07:00).
    private var tonightWindow: NightWindow {
        let now = Date()
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: now)
        let isWeekend = weekday == 1 || weekday == 7
        if isWeekend {
            // If it's weekend and the start time hasn't passed yet, use today’s window,
            // otherwise fall back to the original logic.
            if let todayStart = NightWindow.default.start(after: now),
               calendar.isDate(now, inSameDayAs: todayStart) {
                return policy.window(forStartOn: todayStart)
            }
        }
        guard let start = NightWindow.default.start(after: now) else { return policy.weekdayWindow }
        return policy.window(forStartOn: start)
    }

    /// Resolved from-to for tonight, so the sheet never shows a constant.
    ///
    /// Built from the *resolved* start and end rather than from today's clock
    /// readings: with a window that wraps midnight, "today at 07:00" is before the
    /// start and the alarm would silently disappear.
    private var tonightText: String {
        guard let start = tonightWindow.start(after: Date()),
              let end = tonightWindow.end(startingAt: start)
        else { return "" }
        let day = DateFormatter()
        day.dateFormat = "EEE d. MMM"
        let clock = DateFormatter()
        clock.timeStyle = .short
        clock.dateStyle = .none
        var text = "\(day.string(from: start)) · \(tonightWindow.startLabel)–\(tonightWindow.endLabel)"
        if policy.alarmEnabled, let alarm = policy.alarmDate(start: start, end: end) {
            text += " · alarm \(clock.string(from: alarm))"
        }
        return text
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(tonightText)
                        .font(.system(.subheadline, design: .rounded).weight(.medium))
                } header: {
                    Text("Tonight")
                } footer: {
                    Text("Until is the hard stop: recording ends there even if the alarm was missed or snoozed. Start after end means the window runs past midnight.")
                }

                Section("Mon–Fri") {
                    DatePicker("From", selection: windowStartBinding(.weekday), displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: windowEndBinding(.weekday), displayedComponents: .hourAndMinute)
                }

                Section("Weekend") {
                    DatePicker("From", selection: windowStartBinding(.weekend), displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: windowEndBinding(.weekend), displayedComponents: .hourAndMinute)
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
                    Button {
                        if isArmed {
                            sessionManager.disarm()
                        } else {
                            var updated = policy
                            updated.mode = .scheduled
                            sessionManager.applyPolicy(updated)
                            Task { await sessionManager.armSession() }
                        }
                        dismiss()
                    } label: {
                        Label(isArmed ? "Disarm tonight" : "Arm for tonight",
                              systemImage: isArmed ? "star.slash" : "star.fill")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(isArmed ? Theme.coral : Theme.indigo)
                } footer: {
                    if let plan = sessionManager.armedPlan {
                        Text(preview(plan))
                    } else {
                        Text("Tapping the moon still records immediately — this only schedules tonight.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .tint(Theme.indigo)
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

    private enum Group {
        case weekday, weekend
    }

    private func windowStartBinding(_ group: Group) -> Binding<Date> {
        let window = window(group)
        return binding(hour: window.startHour, minute: window.startMinute) { hour, minute in
            updateWindow(group) { $0.startHour = hour; $0.startMinute = minute }
        }
    }

    private func windowEndBinding(_ group: Group) -> Binding<Date> {
        let window = window(group)
        return binding(hour: window.endHour, minute: window.endMinute) { hour, minute in
            updateWindow(group) { $0.endHour = hour; $0.endMinute = minute }
        }
    }

    private func window(_ group: Group) -> NightWindow {
        group == .weekday ? policy.weekdayWindow : policy.weekendWindow
    }

    private var alarmBinding: Binding<Date> {
        Binding(
            get: {
                let end = date(hour: tonightWindow.endHour, minute: tonightWindow.endMinute)
                return end.addingTimeInterval(-Double(max(policy.alarmLeadMinutes, 0)) * 60)
            },
            set: { chosen in
                // Stored as a lead before the hard stop, so moving the window moves
                // the alarm with it instead of leaving it behind.
                let end = date(hour: tonightWindow.endHour, minute: tonightWindow.endMinute)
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

    private func updateWindow(_ group: Group, _ mutate: (inout NightWindow) -> Void) {
        var updated = policy
        var target = window(group)
        mutate(&target)
        guard target.isValid else { return }
        if group == .weekday {
            updated.weekdayWindow = target
        } else {
            updated.weekendWindow = target
        }
        sessionManager.applyPolicy(updated)
    }
}
