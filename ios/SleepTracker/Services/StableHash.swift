import Foundation

/// FNV-1a, 64 bit — the app's only hash.
///
/// It was implemented twice: once for the analysis fingerprint (`AnalysisStore`) and
/// once for the chart cache (`InsightsStore`). Two copies of one idea do not crash when
/// they drift, they stop matching — a cache that never hits and an answer that looks
/// new every time. Not `Hasher`: that one is seeded per process, so a stored
/// fingerprint would differ after a relaunch.
enum StableHash {
    static func fnv1a(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325      // offset basis
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3      // prime
        }
        return String(hash, radix: 16)
    }
}
