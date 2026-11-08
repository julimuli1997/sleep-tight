import Foundation

// Verifies the window arithmetic: which night, which start, which hard stop, when
// the alarm rings, and that manual mode has no window at all.
//
//   swiftc -parse-as-library -O -o /tmp/arming \
//     scripts/verify_arming_policy.swift \
//     ios/SleepTracker/Services/ArmingPolicy.swift && /tmp/arming

nonisolated(unsafe) var failures = 0

func check(_ name: String, _ condition: Bool, _ detail: String) {
    if condition {
        print("  PASS \(name) — \(detail)")
    } else {
        failures += 1
        print("  FAIL \(name) — \(detail)")
    }
}

func stamp(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int,
           _ calendar: Calendar) -> Date {
    var components = DateComponents()
    components.year = year; components.month = month; components.day = day
    components.hour = hour; components.minute = minute
    return calendar.date(from: components)!
}

func hhmm(_ date: Date, _ calendar: Calendar) -> String {
    let c = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
    return String(format: "%02d.%02d %02d:%02d", c.day ?? 0, c.month ?? 0, c.hour ?? 0, c.minute ?? 0)
}

@main
struct Harness {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!

        var policy = ArmingPolicy(mode: .scheduled)
        policy.weekdayWindow = NightWindow(startHour: 1, startMinute: 0, endHour: 7, endMinute: 0)
        policy.weekendWindow = NightWindow(startHour: 2, startMinute: 0, endHour: 9, endMinute: 0)

        print("window Mo–Fr \(policy.weekdayWindow.startLabel)–\(policy.weekdayWindow.endLabel) · "
              + "Sa–So \(policy.weekendWindow.startLabel)–\(policy.weekendWindow.endLabel) · "
              + "alarm −\(policy.alarmLeadMinutes) min\n")

        // 1. Thursday 22:14 → tonight's 01:00 (Friday), weekday window.
        let thursday = stamp(2026, 11, 5, 22, 14, calendar)   // Thursday
        let plan = policy.plan(after: thursday, calendar: calendar)!
        check("evening arm targets tonight", hhmm(plan.start, calendar) == "06.11 01:00", hhmm(plan.start, calendar))
        check("hard stop is 07:00 the same morning", hhmm(plan.end, calendar) == "06.11 07:00", hhmm(plan.end, calendar))
        check("alarm is 15 min before the stop", plan.alarm.map { hhmm($0, calendar) } == "06.11 06:45",
              plan.alarm.map { hhmm($0, calendar) } ?? "nil")
        check("wake is 60 s before the start", Int(plan.start.timeIntervalSince(plan.wake)) == 60, "60 s")
        check("a future night is not in progress", !plan.inProgress, "inProgress == false")

        // 2. Armed at 00:58 → still tonight, not tomorrow.
        let late = stamp(2026, 11, 6, 0, 58, calendar)
        let latePlan = policy.plan(after: late, calendar: calendar)!
        check("arming at 00:58 still starts tonight", hhmm(latePlan.start, calendar) == "06.11 01:00",
              hhmm(latePlan.start, calendar))

        // 3. Friday evening → the night starts on Saturday, so the weekend window.
        let friday = stamp(2026, 11, 6, 22, 0, calendar)
        let weekendPlan = policy.plan(after: friday, calendar: calendar)!
        check("weekend window applies to a Friday night", hhmm(weekendPlan.start, calendar) == "07.11 02:00",
              hhmm(weekendPlan.start, calendar))
        check("weekend hard stop follows its own window", hhmm(weekendPlan.end, calendar) == "07.11 09:00",
              hhmm(weekendPlan.end, calendar))

        // 4. A window that wraps midnight: 23:00 → 07:00 next day.
        let wrapping = NightWindow(startHour: 23, startMinute: 0, endHour: 7, endMinute: 0)
        let wrapStart = wrapping.start(after: stamp(2026, 11, 6, 20, 0, calendar), calendar: calendar)!
        let wrapEnd = wrapping.end(startingAt: wrapStart, calendar: calendar)!
        check("window wraps past midnight", hhmm(wrapStart, calendar) == "06.11 23:00" && hhmm(wrapEnd, calendar) == "07.11 07:00",
              "\(hhmm(wrapStart, calendar)) → \(hhmm(wrapEnd, calendar))")
        check("wrapsMidnight flag", wrapping.wrapsMidnight, "true")

        // 5. Alarm suppressed when the lead would put it before the start.
        var shortWindow = NightWindow(startHour: 1, startMinute: 0, endHour: 1, endMinute: 10)
        shortWindow.endMinute = 10
        let start = stamp(2026, 11, 6, 1, 0, calendar)
        let end = stamp(2026, 11, 6, 1, 10, calendar)
        check("alarm is dropped when it would ring before the start",
              policy.alarmDate(start: start, end: end) == nil, "nil")

        // 6. Manual mode has no plan — the feature-off contract.
        var manual = policy
        manual.mode = .manual
        check("manual mode resolves no plan", manual.plan(after: thursday, calendar: calendar) == nil, "nil")
        check("manual mode is not enabled", !manual.isEnabled, "isEnabled == false")
        check("resolve is independent of the mode",
              manual.resolve(after: thursday, calendar: calendar)?.start == plan.start, "same start")

        // 7. Clamping: nonsense must not reach the scheduler.
        var broken = ArmingPolicy(mode: .scheduled)
        broken.weekdayWindow = NightWindow(startHour: 31, startMinute: -4, endHour: 99, endMinute: 0)
        broken.alarmLeadMinutes = -30
        broken.calibrationLead = -900
        let fixed = broken.clamped()
        check("clamped window", fixed.weekdayWindow.startHour == 23 && fixed.weekdayWindow.endHour == 23
              || fixed.weekdayWindow == .default, "\(fixed.weekdayWindow.startLabel)–\(fixed.weekdayWindow.endLabel)")
        check("clamped alarm lead keeps the alarm inside the window", fixed.alarmLeadMinutes == 1,
              "\(fixed.alarmLeadMinutes)")
        check("clamped calibration lead", fixed.calibrationLead == 0, "\(fixed.calibrationLead)")
        var silent = ArmingPolicy(mode: .scheduled)
        silent.alarmEnabled = false
        silent.alarmLeadMinutes = 0
        check("a disabled alarm may keep a zero lead", silent.clamped().alarmLeadMinutes == 0, "0")

        // 8. DST: a window across the spring-forward night keeps its wall-clock end.
        let beforeDST = stamp(2026, 3, 28, 22, 0, calendar)
        let dstPlan = policy.plan(after: beforeDST, calendar: calendar)!
        // 2026-03-28 is a Saturday, so the *weekend* window applies: 02:00 → 09:00.
        let dstParts = calendar.dateComponents([.hour, .minute], from: dstPlan.end)
        check("DST does not move the hard stop", dstParts.hour == 9 && dstParts.minute == 0,
              hhmm(dstPlan.end, calendar))
        check("DST night is one hour shorter", Int(dstPlan.end.timeIntervalSince(dstPlan.start)) == 6 * 3600,
              "\(Int(dstPlan.end.timeIntervalSince(dstPlan.start)) / 3600) h statt 7")

        // 9. Round trip.
        let decoded = try! JSONDecoder().decode(ArmingPolicy.self, from: try! JSONEncoder().encode(policy))
        check("policy round-trips through Codable", decoded == policy, "equal")

        // 10. Old stored shape (startHour/startMinute, no windows) migrates instead
        //     of resetting the mode.
        let legacy = #"{"mode":"scheduled","startHour":3,"startMinute":30}"#.data(using: .utf8)!
        let migrated = try! JSONDecoder().decode(ArmingPolicy.self, from: legacy)
        check("legacy policy migrates", migrated.mode == .scheduled
              && migrated.weekdayWindow.startLabel == "03:30"
              && migrated.weekdayWindow.endLabel == "09:30",
              "\(migrated.weekdayWindow.startLabel)–\(migrated.weekdayWindow.endLabel)")

        // ---------------------------------------------------------------------
        // 11. The reported bug, with the policy that is actually stored on the
        //     device: Mo–Fr 03:00–10:00, Sa–So 03:00–09:00, alarm lead 0.
        //     The old probe asked for a fixed 01:00 as "the next night", so every
        //     arming between 01:00 and the user's own 03:00 start landed on the
        //     *next* day and took the other group's window with it.
        // ---------------------------------------------------------------------
        var stored = ArmingPolicy(mode: .scheduled)
        stored.weekdayWindow = NightWindow(startHour: 3, startMinute: 0, endHour: 10, endMinute: 0)
        stored.weekendWindow = NightWindow(startHour: 3, startMinute: 0, endHour: 9, endMinute: 0)
        stored.alarmLeadMinutes = 0
        let device = stored.clamped()
        print("\nwindow Mo–Fr \(device.weekdayWindow.startLabel)–\(device.weekdayWindow.endLabel) · "
              + "Sa–So \(device.weekendWindow.startLabel)–\(device.weekendWindow.endLabel) · "
              + "alarm −\(device.alarmLeadMinutes) min (stored lead 0, repaired)\n")

        // Sunday 02:30 — before the start, still the night of Sat → Sun.
        let sunEarly = stamp(2026, 11, 8, 2, 30, calendar)
        let sunEarlyPlan = device.plan(after: sunEarly, calendar: calendar)!
        check("weekend night before its start keeps the weekend window",
              hhmm(sunEarlyPlan.start, calendar) == "08.11 03:00"
              && hhmm(sunEarlyPlan.end, calendar) == "08.11 09:00",
              "\(hhmm(sunEarlyPlan.start, calendar)) → \(hhmm(sunEarlyPlan.end, calendar))")
        check("weekend night does not use the Mon–Fri stop",
              sunEarlyPlan.window == device.weekendWindow,
              "\(sunEarlyPlan.window.startLabel)–\(sunEarlyPlan.window.endLabel)")

        // Sunday 03:07 — the night is already open; arming means the rest of *it*.
        let sunNight = stamp(2026, 11, 8, 3, 7, calendar)
        let openPlan = device.plan(after: sunNight, calendar: calendar)!
        check("arming inside the open night does not jump to Monday",
              hhmm(openPlan.end, calendar) == "08.11 09:00",
              hhmm(openPlan.end, calendar))
        check("the open night is marked and starts now",
              openPlan.inProgress && openPlan.start == sunNight,
              "inProgress=\(openPlan.inProgress)")
        check("the open night keeps the weekend alarm", openPlan.alarm.map { hhmm($0, calendar) } == "08.11 08:59",
              openPlan.alarm.map { hhmm($0, calendar) } ?? "nil")

        // Sunday 09:30 — the weekend night is over, so Monday's Mon–Fri night is next.
        let sunLate = stamp(2026, 11, 8, 9, 30, calendar)
        let mondayPlan = device.plan(after: sunLate, calendar: calendar)!
        check("after the weekend night the Mon–Fri night is next",
              hhmm(mondayPlan.start, calendar) == "09.11 03:00"
              && hhmm(mondayPlan.end, calendar) == "09.11 10:00",
              "\(hhmm(mondayPlan.start, calendar)) → \(hhmm(mondayPlan.end, calendar))")
        check("that night is not in progress", !mondayPlan.inProgress, "inProgress == false")

        // Friday 05:00 — a weekday night that is open right now.
        let friNight = stamp(2026, 11, 6, 5, 0, calendar)
        let friOpen = device.plan(after: friNight, calendar: calendar)!
        check("an open Mon–Fri night stops at its own 10:00",
              friOpen.inProgress && hhmm(friOpen.end, calendar) == "06.11 10:00",
              "\(hhmm(friOpen.end, calendar))")

        // Saturday 22:00 — weekend window, still ahead.
        let satEve = stamp(2026, 11, 7, 22, 0, calendar)
        let satPlan = device.plan(after: satEve, calendar: calendar)!
        check("Saturday evening arms the weekend night",
              hhmm(satPlan.start, calendar) == "08.11 03:00"
              && satPlan.window == device.weekendWindow,
              "\(hhmm(satPlan.start, calendar)) · \(satPlan.window.startLabel)–\(satPlan.window.endLabel)")

        // 12. Arming inside the open night when the alarm moment has passed: no
        //     retro-active alarm, the hard stop still stands.
        var longLead = device
        longLead.alarmLeadMinutes = 60
        let lateInNight = stamp(2026, 11, 8, 8, 30, calendar)
        let lateOpen = longLead.plan(after: lateInNight, calendar: calendar)!
        check("an alarm in the past is not scheduled", lateOpen.alarm == nil,
              lateOpen.alarm.map { hhmm($0, calendar) } ?? "nil")
        check("the open night still has its hard stop", hhmm(lateOpen.end, calendar) == "08.11 09:00",
              hhmm(lateOpen.end, calendar))

        // 13. A weekend window that starts earlier than the weekday one: the start of
        //     the earliest night decides, not a fixed clock time.
        var early = ArmingPolicy(mode: .scheduled)
        early.weekdayWindow = NightWindow(startHour: 23, startMinute: 0, endHour: 6, endMinute: 30)
        early.weekendWindow = NightWindow(startHour: 22, startMinute: 0, endHour: 10, endMinute: 0)
        let saturdayNoon = stamp(2026, 11, 7, 12, 0, calendar)
        let earlyPlan = early.plan(after: saturdayNoon, calendar: calendar)!
        check("the earliest future start wins", hhmm(earlyPlan.start, calendar) == "07.11 22:00",
              hhmm(earlyPlan.start, calendar))
        check("its own group follows that start", earlyPlan.window == early.weekendWindow,
              "\(earlyPlan.window.startLabel)–\(earlyPlan.window.endLabel)")

        print(failures == 0 ? "\nALL CHECKS PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
