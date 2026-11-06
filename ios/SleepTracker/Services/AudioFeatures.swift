import Accelerate
import AVFoundation

/// Acoustic metrics for one clip, computed on the device.
///
/// Port of the backend's `acoustics.py`, deliberately arithmetic-for-arithmetic:
/// these numbers are the model's only substitute for hearing the audio, and a
/// silent change in how they are computed would change every summary without
/// anything failing. The reference numbers for `storage/1_4bd89852cba3.m4a` are
/// peak 0.1 dBFS, rms −29.9 dBFS, zcr 2187/s, centroid 1619 Hz — the harness
/// `scripts/verify_audio_features.swift` asserts them.
///
/// Bands are chosen so the numbers are interpretable without a spectrogram:
/// low = chest rumble / snoring fundamental, speech = telephone band, mid = hiss
/// and mouth noise, high = room noise and rustling.
struct AudioFeatures: Codable, Equatable {
    var durationSeconds: Double
    var sampleRate: Double
    var peakDbfs: Double
    var rmsDbfs: Double
    var zcrPerSecond: Double
    var spectralCentroidHz: Double
    var bandEnergyDb: [String: Double]

    /// Anything longer is truncated: the clip is 30 s, and an analysis of the first
    /// 30 s is exactly what it is for.
    static let maximumSeconds: Double = 30
    private static let frameLength = 1024
    private static let hopLength = 512

    private static let bands: [(String, Double, Double)] = [
        ("low_60_300", 60, 300),
        ("speech_300_3400", 300, 3_400),
        ("mid_3400_8000", 3_400, 8_000),
        ("high_8000_16000", 8_000, 16_000)
    ]

    private enum CodingKeys: String, CodingKey {
        case durationSeconds = "duration_seconds"
        case sampleRate = "sample_rate"
        case peakDbfs = "peak_dbfs"
        case rmsDbfs = "rms_dbfs"
        case zcrPerSecond = "zcr_per_second"
        case spectralCentroidHz = "spectral_centroid_hz"
        case bandEnergyDb = "band_energy_db"
    }

    /// nil is the honest answer for a truncated or undecodable file: the payload
    /// simply carries no metrics for that event instead of inventing zeros.
    static func analyse(url: URL) -> AudioFeatures? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let rate = format.sampleRate
        guard rate > 0 else { return nil }

        let limit = Int(rate * maximumSeconds)
        let capacity = AVAudioFrameCount(min(Int(file.length), limit))
        guard capacity >= AVAudioFrameCount(frameLength),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity),
              (try? file.read(into: buffer)) != nil,
              let channels = buffer.floatChannelData
        else { return nil }

        let frames = min(Int(buffer.frameLength), limit)
        guard frames >= frameLength else { return nil }

        // Mono mix: PyAV averaged the channels, so identical audio must give
        // identical numbers here.
        let channelCount = Int(format.channelCount)
        var audio = [Float](repeating: 0, count: frames)
        for channel in 0..<channelCount {
            let samples = channels[channel]
            for index in 0..<frames { audio[index] += samples[index] }
        }
        if channelCount > 1 {
            let scale = 1 / Float(channelCount)
            for index in 0..<frames { audio[index] *= scale }
        }

        var peak: Float = 0
        var sumSquares = 0.0
        var crossings = 0
        var previousNonNegative = audio[0] >= 0
        for index in 0..<frames {
            let value = audio[index]
            peak = max(peak, abs(value))
            sumSquares += Double(value) * Double(value)
            let nonNegative = value >= 0
            if index > 0, nonNegative != previousNonNegative { crossings += 1 }
            previousNonNegative = nonNegative
        }
        let rms = (sumSquares / Double(frames)).squareRoot()

        // Frame-wise power spectrum, averaged: one FFT over the whole clip would let
        // a single click dominate every band.
        guard let spectrum = averagePowerSpectrum(audio, rate: rate) else { return nil }
        let power = spectrum.power
        let frequencies = spectrum.frequencies
        let total = power.reduce(0, +)
        let centroid = total > 0
            ? zip(power, frequencies).reduce(0) { $0 + $1.0 * $1.1 } / total
            : 0

        var bandEnergy: [String: Double] = [:]
        for (name, low, high) in bands {
            var sum = 0.0
            for index in 0..<power.count {
                let frequency = frequencies[index]
                if frequency >= low, frequency < high { sum += power[index] }
            }
            bandEnergy[name] = rounded(sum > 0 ? 10 * log10(sum) : -160)
        }

        return AudioFeatures(
            durationSeconds: rounded(Double(frames) / rate, places: 2),
            sampleRate: rate,
            peakDbfs: rounded(decibels(Double(peak))),
            rmsDbfs: rounded(decibels(rms)),
            zcrPerSecond: rounded(Double(crossings) / Double(frames) * rate),
            spectralCentroidHz: rounded(centroid),
            bandEnergyDb: bandEnergy
        )
    }

    // MARK: - Spectrum

    /// Hann-windowed frames of 1024 samples, hop 512, magnitudes squared and
    /// averaged — the same shape numpy produced.
    private static func averagePowerSpectrum(
        _ audio: [Float],
        rate: Double
    ) -> (power: [Double], frequencies: [Double])? {
        let n = frameLength
        let bins = n / 2 + 1
        guard let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(n), .FORWARD) else {
            return nil
        }
        defer { vDSP_DFT_DestroySetup(setup) }

        var window = [Float](repeating: 0, count: n)
        for index in 0..<n {
            // np.hanning(n) is symmetric: 0.5 − 0.5·cos(2πi/(n−1)).
            window[index] = 0.5 - 0.5 * cos(2 * .pi * Float(index) / Float(n - 1))
        }

        var powerSum = [Double](repeating: 0, count: bins)
        var inputReal = [Float](repeating: 0, count: n)
        let inputImag = [Float](repeating: 0, count: n)
        var outputReal = [Float](repeating: 0, count: n)
        var outputImag = [Float](repeating: 0, count: n)
        var frameCount = 0

        var start = 0
        while start + n <= audio.count {
            for index in 0..<n { inputReal[index] = audio[start + index] * window[index] }
            vDSP_DFT_Execute(setup, inputReal, inputImag, &outputReal, &outputImag)
            for bin in 0..<bins {
                let real = Double(outputReal[bin])
                let imaginary = Double(outputImag[bin])
                powerSum[bin] += real * real + imaginary * imaginary
            }
            frameCount += 1
            start += hopLength
        }
        guard frameCount > 0 else { return nil }

        for bin in 0..<bins { powerSum[bin] /= Double(frameCount) }
        let frequencies = (0..<bins).map { Double($0) * rate / Double(n) }
        return (powerSum, frequencies)
    }

    // MARK: - Helpers

    /// Amplitude → dBFS, floored at −160 so silence is not −infinity.
    private static func decibels(_ amplitude: Double) -> Double {
        guard amplitude > 0 else { return -160 }
        return max(-160, 20 * log10(amplitude))
    }

    private static func rounded(_ value: Double, places: Int = 1) -> Double {
        let factor = pow(10.0, Double(places))
        return (value * factor).rounded() / factor
    }
}
