import SwiftUI

/// Design tokens for Sleep Tight.
///
/// The palette comes straight from the app icon: an indigo-to-violet night, a
/// cream-to-gold moon, and a warm coral for "live". Everything here is adaptive
/// — the brand gradient never sits on a surface it cannot be read against.
enum Theme {
    // Brand fills (fixed: they sit on the moon, the icon and the gradient)
    static let violet = Color(red: 0.545, green: 0.435, blue: 0.980)   // #8B6FFA
    static let cream  = Color(red: 1.000, green: 0.980, blue: 0.925)
    static let gold   = Color(red: 0.949, green: 0.827, blue: 0.596)

    // Accents are used as ink, so they adapt: darker on white, lighter on night.
    // A single indigo fails one of the two — it disappears in dark mode.
    static let indigo = adaptive(light: (0.353, 0.290, 0.882), dark: (0.627, 0.549, 1.000))
    static let goldInk = adaptive(light: (0.760, 0.545, 0.176), dark: (0.949, 0.827, 0.596))
    static let coral = adaptive(light: (0.839, 0.286, 0.243), dark: (0.949, 0.478, 0.427))
    static let mint  = adaptive(light: (0.114, 0.549, 0.455), dark: (0.416, 0.847, 0.760))

    private static func adaptive(light: (Double, Double, Double),
                                 dark: (Double, Double, Double)) -> Color {
        Color(UIColor { trait in
            let c = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }

    static let radius: CGFloat = 24

    static var accent: LinearGradient {
        LinearGradient(colors: [indigo, violet], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static var moon: LinearGradient {
        LinearGradient(colors: [Color(red: 1.0, green: 0.996, blue: 0.976), cream, gold],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// The moon while it is listening: the same light, warmed up.
    static var listening: LinearGradient {
        LinearGradient(colors: [Color(red: 1.0, green: 0.925, blue: 0.851),
                                Color(red: 1.0, green: 0.753, blue: 0.663),
                                coral],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// "Tonight is booked": the star chip's fill, and the moon's warm family.
    static var goldGradient: LinearGradient {
        LinearGradient(colors: [Color(red: 1.0, green: 0.965, blue: 0.878), gold],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Ink that stays readable on the gold gradient.
    static let onGold = Color(red: 0.231, green: 0.165, blue: 0.043)

    /// Mint → gold → coral, so the meter keeps its "quiet/loud" meaning without
    /// dropping a traffic light into a night sky.
    static var level: LinearGradient {
        LinearGradient(colors: [mint, gold, coral], startPoint: .leading, endPoint: .trailing)
    }

    // Adaptive surfaces
    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.white
    }

    static func fieldFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.035)
    }

    static func hairline(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
    }

    static func shadow(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.45) : Color.black.opacity(0.07)
    }

    // MARK: - Sleep phases

    /// Phase hues come from the existing palette: deep = indigo, REM = violet,
    /// light = gold, awake = coral.
    ///
    /// Colour is the *second* encoding. On the hypnogram a phase is identified by its
    /// band on the axis (and its label), so a reader with colour blindness loses
    /// nothing but ornament.
    static func phase(_ phase: SleepPhase) -> Color {
        switch phase {
        case .deep: return indigo
        case .rem: return violet
        case .light: return goldInk
        case .awake: return coral
        case .unknown: return Color.secondary
        }
    }
}

// MARK: - Background

/// Full-bleed night (or a lavender wash in light mode) with two soft blooms.
struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(red: 0.043, green: 0.051, blue: 0.149),
                       Color(red: 0.090, green: 0.078, blue: 0.243),
                       Color(red: 0.188, green: 0.118, blue: 0.388)]
                    : [Color(red: 0.980, green: 0.976, blue: 1.000),
                       Color(red: 0.953, green: 0.945, blue: 0.996),
                       Color(red: 0.925, green: 0.914, blue: 0.996)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(colors: [Theme.violet.opacity(scheme == .dark ? 0.34 : 0.16), .clear],
                           center: UnitPoint(x: 0.12, y: 0.02),
                           startRadius: 8, endRadius: 430)
            RadialGradient(colors: [Theme.indigo.opacity(scheme == .dark ? 0.28 : 0.10), .clear],
                           center: UnitPoint(x: 0.92, y: 0.92),
                           startRadius: 8, endRadius: 390)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Card

private struct CardStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .fill(Theme.surface(scheme))
                    .shadow(color: Theme.shadow(scheme), radius: 20, y: 10)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(Theme.hairline(scheme), lineWidth: 1)
            }
    }
}

extension View {
    func card(padding: CGFloat = 20) -> some View { modifier(CardStyle(padding: padding)) }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.headline, design: .rounded))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .foregroundStyle(.white)
            .background {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .fill(Theme.accent)
                    .opacity(isEnabled ? 1 : 0.45)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 1)
            }
            .shadow(color: Theme.indigo.opacity(configuration.isPressed ? 0.18 : 0.32),
                    radius: configuration.isPressed ? 8 : 18, y: configuration.isPressed ? 4 : 9)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

/// Quiet secondary action that still belongs to the same family.
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, design: .rounded).weight(.medium))
            .foregroundStyle(Theme.indigo)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background {
                Capsule().fill(Theme.indigo.opacity(configuration.isPressed ? 0.16 : 0.10))
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

// MARK: - Field

struct FieldRow: View {
    let icon: String
    let placeholder: String
    @Binding var text: String
    var isSecure = false
    var keyboard: UIKeyboardType = .default
    var contentType: UITextContentType?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.indigo.opacity(0.9))
                .frame(width: 20)

            Group {
                if isSecure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .font(.body)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(keyboard)
            .textContentType(contentType)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 15)
        .background {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Theme.fieldFill(scheme))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Theme.hairline(scheme), lineWidth: 1)
        }
    }
}

// MARK: - Segmented control

/// Two-state pill switch with a sliding thumb — used for Login / Register.
struct SegmentedToggle: View {
    @Binding var isSecond: Bool
    let first: String
    let second: String
    @Namespace private var thumb
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 4) {
            segment(first, selected: !isSecond) { isSecond = false }
            segment(second, selected: isSecond) { isSecond = true }
        }
        .padding(4)
        .background {
            Capsule().fill(Theme.fieldFill(scheme))
        }
    }

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { action() }
        } label: {
            Text(title)
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .foregroundStyle(selected ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background {
                    if selected {
                        Capsule()
                            .fill(Theme.accent)
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Status pill

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.14)))
            .foregroundStyle(color)
    }
}

// MARK: - Moon button

/// The record control *is* the moon: tapping the crescent starts the night,
/// tapping it again stops. While listening it warms up, breathes, and answers
/// the microphone level.
struct MoonButton: View {
    let isRecording: Bool
    let level: CGFloat
    let action: () -> Void

    @State private var breathe = false
    @Environment(\.colorScheme) private var scheme

    private var fill: AnyShapeStyle {
        isRecording ? AnyShapeStyle(Theme.listening) : AnyShapeStyle(Theme.moon)
    }

    private var halo: Color {
        isRecording ? Theme.coral : (scheme == .dark ? Theme.violet : Theme.indigo)
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [halo.opacity(0.38), halo.opacity(0.12), halo.opacity(0)],
                                         center: .center, startRadius: 8, endRadius: 168))
                    .frame(width: 336, height: 336)
                    .scaleEffect(breathe ? 1.05 : 0.97)
                    .opacity(isRecording ? 1.0 : 0.85)

                Image(systemName: "moon.fill")
                    .font(.system(size: 172))
                    .foregroundStyle(fill)
                    .shadow(color: halo.opacity(0.45), radius: 28, y: 8)
                    .scaleEffect(1 + 0.045 * level)
                    .offset(x: -4, y: -2)
            }
            .frame(width: 310, height: 300)
            .contentShape(Circle())
        }
        .buttonStyle(PressableMoonStyle())
        .accessibilityLabel(isRecording ? "Stop recording" : "Start recording")
        .accessibilityHint(isRecording ? "Stops this sleep session" : "Starts listening for the night")
        .onAppear {
            withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) { breathe = true }
        }
    }
}

private struct PressableMoonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.35, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// MARK: - Section label

struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(0.8)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Night window button

/// The star in the toolbar: "tonight is booked".
///
/// Unarmed it is a quiet chip that belongs to the same surface family as the
/// cards. Armed it fills with the moon's gold and glows, because that is the
/// state the user has to be able to read at a glance from across the room.
struct NightWindowButton: View {
    let isArmed: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isArmed ? AnyShapeStyle(Theme.goldGradient) : AnyShapeStyle(Theme.surface(scheme)))

                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isArmed ? Theme.gold.opacity(0.85) : Theme.hairline(scheme),
                                  lineWidth: 1)

                Image(systemName: isArmed ? "star.fill" : "star")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isArmed ? Theme.onGold : Theme.goldInk)
                    .symbolEffect(.bounce, value: isArmed)
            }
            .frame(width: 34, height: 34)
            .shadow(color: isArmed ? Theme.gold.opacity(0.45) : Theme.shadow(scheme),
                    radius: isArmed ? 10 : 4, y: 2)
            // 34 pt visual, 44 pt touch target — the glass capsule used to pad it.
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.35, dampingFraction: 0.68), value: isArmed)
        .accessibilityLabel(isArmed ? "Night window, armed" : "Night window")
        .accessibilityHint("Choose when recording starts tonight")
    }
}
