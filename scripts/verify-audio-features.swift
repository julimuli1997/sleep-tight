import AVFoundation
import Foundation

// Asserts that the on-device port reproduces the numbers the backend produced for
// the same clip — the whole point of moving the analysis is that it must not change
// silently.
//
//   swiftc -O -o /tmp/verify-features \
//     scripts/verify-audio-features.swift \
//     ios/SleepTracker/Services/AudioFeatures.swift
//   /tmp/verify-features <clip.m4a>
//
// Reference values for storage/1_4bd89852cba3.m4a, measured by running the
// original Python implementation (app/services/acoustics.py from archive/backend)
// on the same file: 16000 Hz, 26.24 s, peak 0.1 dBFS, rms −29.9 dBFS, zcr 2187/s,
// centroid 960 Hz. The "1619 Hz" in older notes was stale — the original code
// says 960, and this harness exists so the two cannot drift apart unnoticed.

func fail(_ message: String) -> Never {
    print("  FAIL \(message)")
    exit(1)
}

func check(_ name: String, _ actual: Double, _ expected: Double, tolerance: Double) {
    let delta = abs(actual - expected)
    if delta <= tolerance {
        print("  PASS \(name) — \(actual) (erwartet \(expected) ± \(tolerance))")
    } else {
        fail("\(name) — \(actual), erwartet \(expected) ± \(tolerance)")
    }
}

@main
struct VerifyAudioFeatures {
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count > 1 else {
            print("usage: verify-features <clip.m4a>")
            exit(2)
        }

        let url = URL(fileURLWithPath: arguments[1])
        guard let features = AudioFeatures.analyse(url: url) else {
            fail("\(url.lastPathComponent) konnte nicht dekodiert werden")
        }

        print("clip \(url.lastPathComponent)")
        check("sample rate", features.sampleRate, 16_000, tolerance: 0)
        check("duration", features.durationSeconds, 26.2, tolerance: 0.2)
        check("peak dBFS", features.peakDbfs, 0.1, tolerance: 0.3)
        check("rms dBFS", features.rmsDbfs, -29.9, tolerance: 0.3)
        check("zcr/s", features.zcrPerSecond, 2_187, tolerance: 25)
        check("centroid Hz", features.spectralCentroidHz, 960, tolerance: 1)

        print("\n  band energy (dB):")
        for name in features.bandEnergyDb.keys.sorted() {
            print("    \(name): \(features.bandEnergyDb[name]!)")
        }

        // The payload must be JSON with the backend's key names, because the prompt refers
        // to them and the model has seen them before.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let json = try? encoder.encode(features),
              let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            fail("nicht als JSON serialisierbar")
        }
        let expectedKeys = [
            "duration_seconds", "sample_rate", "peak_dbfs", "rms_dbfs",
            "zcr_per_second", "spectral_centroid_hz", "band_energy_db"
        ]
        for key in expectedKeys where object[key] == nil {
            fail("JSON-Schlüssel fehlt: \(key)")
        }
        print("\n  JSON keys ok: \(expectedKeys.joined(separator: ", "))")
        print("\nALL CHECKS PASSED")
    }
}
