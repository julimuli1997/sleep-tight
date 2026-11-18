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

    /// The plan the arm button will use.
    ///
    /// One resolution for the header, the group marking and the alarm row. The sheet
    /// used to re-derive the window with its own probe, so it could promise a
    /// different night than the scheduler then got.
    private var resolved: NightPlan? {
        policy.resolve(after: Date(), alarmLead: ArmingSettings.alarmLeadOverride)
    }

    /// The window that actually governs the coming night. Both groups are editable
    /// below, but this is the one that will be used — decided by the *start* of the
    /// night, so arming at 03:07 still names the night being slept in instead of
    /// tomorrow's.
    private var tonightWindow: NightWindow {
        resolved?.window ?? policy.weekdayWindow
    }

    /// Resolved from-to for tonight, so the sheet never shows a constant.
    ///
    /// Named by the morning the night ends on: the night that begins late on the 7th
    /// is talked about as the morning of the 8th. Built from the resolved plan, never
    /// from today's clock readings — with a window that wraps midnight, "today at
    /// 07:00" is before the start and the alarm would silently disappear.
    private var tonightText: String {
        guard let plan = resolved else { return "No night resolved — start and end must differ." }
        let day = DateFormatter()
        day.dateFormat = "EEE d. MMM"
        let clock = DateFormatter()
        clock.timeStyle = .short
        clock.dateStyle = .none
        var text = "\(day.string(from: plan.end)) · \(plan.window.startLabel)–\(plan.window.endLabel)"
        if plan.inProgress {
            text += " · in progress"
        }
        if let alarm = plan.alarm {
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
                    SectionLabel(text: "Tonight")
                } footer: {
                    Text("Until is the hard stop: recording ends there even if the alarm was missed or snoozed. Start after end means the window runs past midnight.")
                }
                .formSurface()

                Section {
                    DatePicker("From", selection: windowStartBinding(.weekday), displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: windowEndBinding(.weekday), displayedComponents: .hourAndMinute)
                } header: {
                    SectionLabel(text: governsTonight(.weekday) ? "Mon–Fri · tonight" : "Mon–Fri")
                } footer: {
                    Text(groupFooter(.weekday))
                }
                .formSurface()

                Section {
                    DatePicker("From", selection: windowStartBinding(.weekend), displayedComponents: .hourAndMinute)
                    DatePicker("Until", selection: windowEndBinding(.weekend), displayedComponents: .hourAndMinute)
                } header: {
                    SectionLabel(text: governsTonight(.weekend) ? "Weekend · tonight" : "Weekend")
                } footer: {
                    Text(groupFooter(.weekend))
                }
                .formSurface()

                Section {
                    Toggle("Alarm", isOn: alarmEnabledBinding)
                    if policy.alarmEnabled {
                        DatePicker("Rings at", selection: alarmBinding, displayedComponents: .hourAndMinute)
                    }
                } header: {
                    SectionLabel(text: "Wake-up")
                } footer: {
                    Text(alarmFooter)
                }
                .formSurface()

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
                .formSurface()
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

    /// Which group the next night belongs to. Both groups stay editable; this is what
    /// makes "I changed the weekend window and nothing happened" impossible to miss.
    private func governsTonight(_ group: Group) -> Bool {
        tonightWindow == window(group)
    }

    private func groupFooter(_ group: Group) -> String {
        guard governsTonight(group) else {
            return group == .weekday
                ? "Not tonight: the next night starts on a weekend day."
                : "Not tonight: the next night starts on a Mon–Fri day."
        }
        return "The next night uses this window."
    }

    private var alarmFooter: String {
        guard policy.alarmEnabled else {
            return "No alarm: the night runs until the window closes."
        }
        guard let plan = resolved else { return "No night resolved." }
        guard plan.alarm != nil else {
            if plan.inProgress {
                return "This night is already running — its alarm moment has passed. The hard stop still ends it."
            }
            return "No alarm for this night: \(policy.alarmLeadMinutes) min before the stop is not inside the window."
        }
        return "Rings \(policy.alarmLeadMinutes) min before the window closes, for both windows. Dismissing it stops the night; snoozing does not."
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
                let lead = Int((end.timeIntervalSince(chosen) / 60).rounded())
                var updated = policy
                // At least one minute: the hard stop fires at the window's end and
                // would cancel an alarm scheduled for that same instant, so a lead of
                // zero means no wake-up at all.
                updated.alarmLeadMinutes = min(max(lead, 1), 240)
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
