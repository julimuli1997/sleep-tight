import SwiftUI

/// The motion band a call site belongs to.
///
/// Bands are named by intent, not by animation value. The old API compared
/// `Animation` values, so any composed animation (a token wrapped in a modifier, or
/// an inline spring) compared unequal and silently fell through to a live fade. A
/// band cannot fail that way: an unknown band resolves to `nil`, never to motion.
enum MotionBand {
    /// Press feedback: one squeeze in, one out.
    case press
    /// Content swap between two states of the same card.
    case swap
    /// A state that enters or leaves.
    case reveal
    /// Selection and armed-state emphasis.
    case emphasize
}

/// The app's three motion bands, and the one place that answers Reduce Motion.
///
/// Every animation here encodes a state change that has already happened; none of
/// them is decoration. Durations stay inside 0.12–0.30 s. These bands never scale;
/// the app's other scales are the press squeeze (1 → 0.985, `PressableMoonStyle`
/// 1 → 0.95), the moon halo (0.97–1.05, gated) and the mic level (up to 1.045,
/// gated) — so the layout at rest is the layout at the end.
enum Motion {
    /// Press feedback: one squeeze in, one out. Response 0.26 s, damping 0.92 —
    /// settles without a visible overshoot. Scale band: 1 → 0.985.
    static let tap = Animation.spring(response: 0.26, dampingFraction: 0.92)

    /// Content swap between two states of the same card: opacity only, 0.18 s.
    static let swap = Animation.easeInOut(duration: 0.18)

    /// A state that enters or leaves: opacity only, 0.22 s.
    static let reveal = Animation.easeOut(duration: 0.22)

    /// Selection and armed-state emphasis: the highlight moves to its new slot.
    /// Response 0.30 s, damping 0.95, so it arrives without bouncing.
    static let emphasize = Animation.spring(response: 0.30, dampingFraction: 0.95)

    /// The animation for `band`, or `nil` when the state change must land with no
    /// transition at all.
    ///
    /// Under Reduce Motion, `press` and `emphasize` describe movement, so they resolve
    /// to `nil` — the state change itself still happens, only without the transition.
    /// `swap` and `reveal` are already opacity-only, so they shorten to a 0.12 s
    /// crossfade, inside the 0.15 s band Reduce Motion allows. Everything else,
    /// including any band added later, defaults to `nil`; nothing falls through to a
    /// live animation.
    static func animation(_ band: MotionBand, reduceMotion: Bool) -> Animation? {
        switch (band, reduceMotion) {
        case (.press, false): return tap
        case (.swap, false): return swap
        case (.reveal, false): return reveal
        case (.emphasize, false): return emphasize
        case (.swap, true), (.reveal, true): return .easeInOut(duration: 0.12)
        default: return nil
        }
    }
}
