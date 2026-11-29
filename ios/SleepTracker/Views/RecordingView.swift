import SwiftUI
import UIKit

struct RecordingView: View {
    @EnvironmentObject var sessionManager: SleepSessionManager
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    /// Observed so the armed screen can say what happens to a sound that is playing —
    /// "will this wreck my recording?" is answered on the screen that arms the night.
    @ObservedObject private var sounds = SoundPlayer.shared
    @State private var showSchedule: Bool

    init() {
        // Diagnostic only, inert without the flag: `-ui.sheet schedule` opens the Night
        // window at launch. A headless simulator has no way to tap the star, so without
        // this the one sheet the Sleep tab owns could never be captured — the same reason
        // `-ui.tab`, `-ui.history` and `-ui.sound` exist.
        _showSchedule = State(initialValue: UserDefaults.standard.string(forKey: "ui.sheet") == "schedule")
    }

    private var isRecording: Bool { sessionManager.isRecording }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The bar's measured room, published by `MainTabView` (`BarClearance`, tested by
    /// `scripts/verify-bar-clearance.swift`). The card ends this far plus 8 pt above the
    /// window's bottom edge, so it cannot drift into the bar at any text size.
    @Environment(\.barClearance) private var barClearance
    @State private var stripeMarch: CGFloat = 0
    /// The live meter's readout is a 38 pt hero number, not a text style. It scales
    /// through `.largeTitle` and is clamped so the meter card keeps its layout.
    @ScaledMetric(relativeTo: .largeTitle) private var dbBaseSize: CGFloat = 38

    private var dbFontSize: CGFloat { min(max(dbBaseSize, 38), 48) }

    var body: some View {
        ZStack {
            navigation

            // December 24th: the drift settles on the top bar, above the glass.
            if Season.isChristmasEve {
                SnowCap()
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private var navigation: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                // The sky the moon lives in: still dust when idle, drifting while
                // the night is live. Faded out before the cards so body text keeps
                // its contrast.
                Starfield(isActive: isRecording)
                    .ignoresSafeArea()
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .white, location: 0),
                            .init(color: .white, location: 0.34),
                            .init(color: .white.opacity(0), location: 0.58)
                        ], startPoint: .top, endPoint: .bottom)
                    }

                // One page column, and the hero is the last thing in it. The hero and
                // the live meter scroll together now, so nothing can move *behind* a
                // card that stays put. The card used to be a sibling row beside a hero
                // that scrolled on its own; that pairing left the hero's viewport clipped
                // 49 pt above a card that never moved (measured on a 402-pt phone), which
                // is what "content disappears behind the card" looked like.
                //
                // `ViewThatFits` still asks "does the page fit?" without measuring: a
                // GeometryReader's height is stale on the first layout — that is why this
                // page never uses a measured `minHeight`. Both candidates contain the
                // whole page, so the fit test can only decide whether the page scrolls.
                ViewThatFits(in: .vertical) {
                    // Fits: one column that centres the hero in the room above the bar.
                    // The column's trailing `barClearance + 8` is what both are measured
                    // against, so the moon is balanced in the area a person can see —
                    // not in the window, whose bottom edge runs *under* the floating
                    // bar (measured: the `safeAreaInset` on the TabView does not
                    // reach this ZStack).
                    pageColumn
                    // Does not fit: one scroll view for the whole page, anchored to the
                    // *bottom* at rest so the part that does not fit is cut off the moon's
                    // halo and not off the last line of text — on an SE the page is
                    // taller than the room, and centring there sliced "Tap the moon to
                    // start" in half. At accessibility sizes the moon wins instead (it is
                    // the tab's only control), which is the rule this anchor already
                    // carried.
                    ScrollView {
                        pageColumn
                    }
                    .defaultScrollAnchor(dynamicTypeSize.isAccessibilitySize ? .top : .bottom)
                    .scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxHeight: .infinity)
            }
            .navigationTitle("Sleep")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // iOS 26 puts every toolbar button in a shared Liquid Glass
                // capsule. The chip already carries its own surface, so two
                // containers stack into a circle around a square — opt out on 26+,
                // keep the plain item on older systems.
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarTrailing) {
                        nightWindowButton
                    }
                    .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        nightWindowButton
                    }
                }
            }
            .sheet(isPresented: $showSchedule) {
                ScheduleSheet()
                    .environmentObject(sessionManager)
            }
            // Coming back from Settings must re-read the permission, otherwise the
            // banner survives a fix the user just made.
            .onAppear { sessionManager.refreshMicrophonePermission() }
            .onChange(of: scenePhase) { _, _ in sessionManager.refreshMicrophonePermission() }
        }
    }

    // MARK: - The hero: the moon, what it is doing, and where it says so

    /// Everything the Sleep tab shows under the navigation bar. One definition, used
    /// twice: `ViewThatFits` measures the plain one to answer "does it fit" and the
    /// identical copy inside a `ScrollView` is the fallback when it does not.
    private var heroContent: some View {
        VStack(spacing: 24) {
            VStack(spacing: 16) {
                // The moon sits behind two clouds that part when the night
                // starts — arrangement B from the proposal.
                ZStack {
                    MoonButton(isRecording: isRecording,
                               level: normalizeLevel(sessionManager.currentLevel)) {
                        toggleRecording()
                    }
                    // Rises slightly as the cloud sinks away from it. Reduce Motion keeps
                    // it parked: the offset never travels, so there is no spring to run.
                    .offset(y: reduceMotion ? 0 : (isRecording ? -22 : 0))
                    .animation(reduceMotion ? nil : .spring(response: 0.95, dampingFraction: 0.8),
                               value: isRecording)

                    MoonClouds()
                        .padding(.horizontal, -22)   // bleed to the screen edges
                }

                statusBlock

                if let issue = startIssue {
                    startIssueCard(issue)
                }

                if let notice = sessionManager.missedNightNotice {
                    missedNightCard(notice)
                }
            }

            if isRecording {
                meterCard
                    // Reduce Motion: fade only; the card does not slide up from the edge.
                    .transition(reduceMotion
                                ? .opacity
                                : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion
                   ? .easeInOut(duration: 0.12)
                   : .spring(response: 0.4, dampingFraction: 0.85),
                   value: isRecording)
    }

    // MARK: - Why the moon did nothing

    /// A denied microphone is not an exception anywhere in AVFoundation: the
    /// session activates, `record()` returns false, and the screen stays put.
    /// This is the sentence that turns that into an explanation.
    private var startIssue: String? {
        if sessionManager.microphoneDenied {
            return "Microphone access is off — nothing can be recorded."
        }
        return sessionManager.errorMessage
    }

    private func startIssueCard(_ message: String) -> some View {
        // Coral @ 12 % was a fill with coral text on it: 3.67:1 at 13 pt. The note role
        // returns the same tint and an ink solved on it (4.60:1).
        let paint = PillResolver.paint(.note(.alert), .app(scheme, contrast: contrast))
        return VStack(spacing: 10) {
            Label(message, systemImage: "mic.slash.fill")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(paint.ink)
            if sessionManager.microphoneDenied {
                Button("Open Settings") { openSystemSettings() }
                    .buttonStyle(SoftButtonStyle())
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(paint.fill, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
        .transition(.opacity)
    }

    /// An armed night that never recorded is not "no data" — it is a broken
    /// promise, and the only honest response is to say so.
    private func missedNightCard(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(.footnote)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous))
            .transition(.opacity)
    }

    private func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - Status under the moon

    private var statusBlock: some View {
        VStack(spacing: 7) {
            if let plan = sessionManager.armedPlan {
                armedStatus(plan)
            } else if isRecording {
                HStack(spacing: 8) {
                    LiveDot()
                    Text("Listening")
                        .font(.system(.headline, design: .rounded))
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(elapsedText)
                            .font(.system(.subheadline, design: .rounded).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text("Tap the moon to stop")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Tap the moon to start")
                    .font(.system(.headline, design: .rounded))

                Text("It listens for snoring, talking and breathing. Audio stays on this iPhone unless you tap Transcribe on a clip.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 290)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isRecording)
    }

    /// Armed: the night is booked, nothing is captured yet. The countdown is the
    /// whole point — "armed" without a visible time is a promise nobody can check.
    private func armedStatus(_ plan: NightPlan) -> some View {
        VStack(spacing: 9) {
            Label("Armed \(plan.window.startLabel)–\(plan.window.endLabel)", systemImage: "moon.zzz.fill")
                .font(.system(.headline, design: .rounded))

            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text("Starts \(countdown(to: plan.start, from: context.date))")
                    .font(.system(.subheadline, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if let alarm = plan.alarm {
                Text("Alarm \(clockText(alarm)) · stops early when you get up")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            soundNote

            // A refused alarm is worth saying out loud: the night still ends at the
            // window's edge, but it will not wake you.
            if let notice = sessionManager.alarmNotice {
                Label(notice, systemImage: "bell.slash")
                    .font(.caption)
                    .foregroundStyle(Theme.ink(.coral, scheme))
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                Button("Start now") { sessionManager.startNow() }
                    .buttonStyle(SoftButtonStyle())
                Button("Disarm") { sessionManager.disarm() }
                    .buttonStyle(SoftButtonStyle())
            }
        }
    }

    /// One line, one job: says whether the sound the user is falling asleep to will be
    /// gone before evidence starts. Silence here is the reason people ask "did it keep
    /// recording the rain?" — so this is not decorative.
    @ViewBuilder
    private var soundNote: some View {
        if let sound = sounds.current {
            Label(
                sounds.isPlaying
                    ? "\(sound.title) · fades out before recording starts"
                    : "\(sound.title) is paused",
                systemImage: sounds.isPlaying ? "speaker.wave.2.fill" : "speaker.slash"
            )
            .font(.caption2)
            .foregroundStyle(sounds.isPlaying ? Theme.ink(.indigo, scheme) : .secondary)
            .multilineTextAlignment(.center)
        }
    }

    /// 06:45 for an alarm date — local clock, the only reading that matters here.
    private func clockText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func countdown(to deadline: Date, from now: Date) -> String {
        let remaining = Int(deadline.timeIntervalSince(now))
        guard remaining > 0 else { return "any moment now" }
        let hours = remaining / 3600
        let minutes = (remaining % 3600) / 60
        let seconds = remaining % 60
        if hours > 0 { return "in \(hours)h \(minutes)m" }
        if minutes > 0 { return "in \(minutes)m \(seconds)s" }
        return "in \(seconds)s"
    }


    private var elapsedText: String {
        guard let start = sessionManager.currentSession?.startedAt else { return "00:00" }
        let seconds = max(0, Int(Date().timeIntervalSince(start)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    /// One chip, two placements (iOS 26 opts out of the shared glass background).
    private var nightWindowButton: some View {
        NightWindowButton(isArmed: sessionManager.armedPlan != nil) {
            showSchedule = true
        }
    }

    // MARK: - Live meter

    private var meterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(dbText(sessionManager.currentLevel))
                    .font(.system(size: dbFontSize, weight: .semibold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("dBFS")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Label("\(sessionManager.detectedEventCount)", systemImage: "waveform")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.ink(.indigo, scheme))
            }

            meterBar

            HStack {
                Text(levelLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(gateSummary)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            // Honest about truncation: past the cap the night keeps recording but
            // stops producing events, and a frozen counter would look like a bug.
            if sessionManager.eventLimitReached {
                Label("Event limit for this night reached — still recording", systemImage: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .card()
    }

    /// The input level, as one bar.
    ///
    /// These four capsules are the one family in the app that is *not* a pill and must not
    /// become one: nothing is written on them, and their colours are the measurement itself
    /// (quiet → loud). A pill's rule — a role, never a fill — exists so a label cannot end
    /// up in its own colour; there is no label here. The level is also given as text right
    /// below (`gateSummary`), which is the accessible channel; this bar is the glance.
    /// `scripts/verify-pill-contrast.swift` (`capsuleAudit`) lists these four as the only
    /// hand-painted `Capsule()` fills in the app, each with this reason, so a fifth one
    /// cannot appear without someone editing the gate.
    private var meterBar: some View {
        let normalized = normalizeLevel(sessionManager.currentLevel)
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))

                Group {
                    if Season.isChristmasEve {
                        // candy cane: white stripes marched over coral
                        ZStack {
                            Capsule().fill(Color(red: 0.937, green: 0.545, blue: 0.502))
                            Capsule()
                                .fill(Color.white)
                                .mask(CandyStripes(spacing: 7))
                                .offset(x: stripeMarch)
                                .onAppear {
                                    guard !reduceMotion else { return }
                                    withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                                        stripeMarch = 14
                                    }
                                }
                        }
                    } else {
                        Capsule().fill(Theme.level)
                    }
                }
                .mask(alignment: .leading) {
                    Rectangle().frame(width: max(10, geo.size.width * normalized))
                }
                .animation(reduceMotion ? nil : .linear(duration: 0.18), value: normalized)
            }
        }
        .frame(height: 10)
    }

    /// Calibration state and the numbers behind the gate, so the level bar is
    /// not the only feedback: "Quiet" only means something next to the floor.
    private var gateSummary: String {
        if sessionManager.calibrationSecondsRemaining > 0 {
            return "calibrating \(sessionManager.calibrationSecondsRemaining)s"
        }
        if let floor = sessionManager.noiseFloorDb {
            return "floor \(dbText(floor)) · gate \(dbText(sessionManager.activeThreshold))"
        }
        return "gate \(dbText(sessionManager.activeThreshold)) fixed"
    }

    /// The page as one column: the hero, centred between the navigation bar and the
    /// floating bar by the two `Spacer`s. The column's trailing `barClearance + 8`
    /// reserves the bar's room, and is the optical floor the hero centres against
    /// (24 pt above the capsule at rest, 32 pt at accessibility sizes, measured on an
    /// SE 3, a 17 Pro and an iPad mini).
    private var pageColumn: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            heroContent
            Spacer(minLength: 0)
        }
        // Outside the hero on purpose: a page that centred into the window's bottom
        // edge (which runs under the bar) put the moon 43 pt too low. This is the
        // number that fixes that.
        .padding(.bottom, barClearance + 8)
    }

    // MARK: - Behaviour

    private func toggleRecording() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        if isRecording {
            sessionManager.stopSession()
        } else if sessionManager.armedUntil != nil {
            // The moon while armed means "just start", not "disarm" — cancelling is
            // its own button, so a stray tap cannot silently lose the night.
            sessionManager.startNow()
        } else if sessionManager.armingEnabled {
            Task { await sessionManager.armSession() }
        } else {
            Task { await sessionManager.startSession() }
        }
    }

    private func dbText(_ value: Float) -> String {
        String(format: "%.0f", value)
    }

    /// Bands are relative to the measured floor once it exists: the gate sits 8 dB
    /// above it, so "Quiet" is exactly the range that will not trigger an event.
    private var levelLabel: String {
        let db = sessionManager.currentLevel
        if let floor = sessionManager.noiseFloorDb {
            if db < floor + 2 { return "Silent" }
            if db < floor + 8 { return "Quiet" }
            if db < floor + 20 { return "Moderate" }
            return "Loud"
        }
        if db < -60 { return "Silent" }
        if db < -35 { return "Quiet" }
        if db < -15 { return "Moderate" }
        return "Loud"
    }

    private func normalizeLevel(_ db: Float) -> CGFloat {
        // Before calibration: fixed -60…0 dBFS scale. Afterwards: floor-6 … +30, so
        // the bar actually moves instead of sitting near zero all night.
        guard let floor = sessionManager.noiseFloorDb else {
            let clamped = max(-60, min(0, db))
            return CGFloat((clamped + 60) / 60)
        }
        let low = floor - 6
        let high = low + 36
        let clamped = max(low, min(high, db))
        return CGFloat((clamped - low) / (high - low))
    }
}

/// Slow blinking dot: "live" without a spinner's urgency.
private struct LiveDot: View {
    @State private var on = false

    var body: some View {
        Circle()
            .fill(Theme.coral)
            .frame(width: 8, height: 8)
            .opacity(on ? 1 : 0.35)
            .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}
