import Accelerate
import AVFoundation
import Foundation

public struct AudioAnalysis: Codable, Sendable {
    /// Summed, normalised pitch-class energy (index 0 = C).
    public var chroma: [Float]
    public var key: MusicalKey
    /// 0...1, how clearly the winning key beat the runner-up.
    public var keyConfidence: Double
    /// Top few key candidates with their correlation scores.
    public var candidates: [KeyCandidate]
    public var bpm: Double
    /// How far the recording sits from A440, in cents.
    public var tuningCents: Double
    /// How many preview clips the result is based on.
    public var clipCount: Int
    /// Seconds of the actual song heard while it played.
    public var liveSeconds: Double
}

/// Running totals of everything heard of one song: preview clips and chunks of
/// live audio. Each piece adds its key and tempo scores, weighted by how long it
/// was, and the answer is read off the totals. Small enough to cache, so a song
/// keeps improving across plays.
public struct SongEvidence: Codable, Sendable {
    public var keySum = [Float](repeating: 0, count: 24)
    public var keyWeight: Float = 0
    public var tempoSum = [Float](repeating: 0, count: TempoFinder.gridBins)
    public var tempoWeight: Float = 0
    public var chromaSum = [Float](repeating: 0, count: 12)
    public var clipCount = 0
    public var liveSeconds = 0.0
    public var bpm = 0.0
    public var tuning: Double?

    public init() {}

    public var isEmpty: Bool { keyWeight == 0 }

    /// Adds one piece of audio. `live` marks audio captured from the player (as
    /// opposed to a preview clip).
    public mutating func add(samples: [Float], sampleRate: Double, live: Bool) throws {
        let seconds = Double(samples.count) / sampleRate
        guard seconds > 5 else { throw AnalysisError.tooShort }
        let weight = Float(seconds / 20)

        let spec = AudioAnalyzer.spectra(samples, sampleRate: sampleRate)
        let (peaks, clipTuning) = AudioAnalyzer.extractPeaks(spec, sampleRate: sampleRate, lowHz: 40, highHz: 2500)
        let chroma = AudioAnalyzer.chromagram(peaks, tuning: clipTuning)
        for i in 0..<12 { chromaSum[i] += weight * chroma[i] }

        if let net = KeyNet.shared {
            let logits = net.logits(spectrogram: AudioAnalyzer.logSpectrogram(spec, sampleRate: sampleRate, tuning: clipTuning))
            for i in 0..<24 { keySum[i] += weight * logits[i] }
        }
        keyWeight += weight

        if let e = TempoFinder.evidence(samples, sampleRate: sampleRate) {
            if e.logits.count == tempoSum.count {
                for i in 0..<tempoSum.count { tempoSum[i] += weight * e.logits[i] }
                tempoWeight += weight
            }
            // The totals pick the tempo region; this piece's autocorrelation gives
            // the exact figure. Keep the first clip's figure unless the region moved.
            let refined = TempoFinder.estimate(e, logits: tempoWeight > 0 ? tempoSum : [])
            if bpm == 0 || abs(refined / bpm - 1) > 0.04 { bpm = refined }
        }

        if tuning == nil { tuning = clipTuning }
        if live { liveSeconds += seconds } else { clipCount += 1 }
    }

    public func analysis() -> AudioAnalysis {
        var chroma = chromaSum
        if let mx = chroma.max(), mx > 0 { chroma = chroma.map { $0 / mx } }

        let ranked: [KeyCandidate]
        let confidence: Double
        if KeyNet.shared != nil, keyWeight > 0 {
            // Learned model: softmax over the 24 keys, confidence is the winner's share.
            ranked = KeyFinder.rank(logits: keySum.map { $0 / keyWeight })
            confidence = ranked[0].score
        } else {
            ranked = KeyFinder.rank(chroma: chroma)
            confidence = max(0, min(1, (ranked[0].score - ranked[1].score) / max(0.05, abs(ranked[0].score)) * 4))
        }
        return AudioAnalysis(
            chroma: chroma,
            key: ranked[0].key,
            keyConfidence: confidence,
            candidates: Array(ranked.prefix(4)),
            bpm: bpm,
            tuningCents: (tuning ?? 0) * 100,
            clipCount: clipCount,
            liveSeconds: liveSeconds
        )
    }
}

public struct KeyCandidate: Codable, Sendable, Hashable {
    public var key: MusicalKey
    public var score: Double
}

public enum AnalysisError: Error, LocalizedError {
    case unreadableAudio
    case tooShort

    public var errorDescription: String? {
        switch self {
        case .unreadableAudio: return "Couldn't decode the audio preview"
        case .tooShort: return "Audio preview was too short to analyse"
        }
    }
}

public enum AudioAnalyzer {
    public static func analyze(fileURL: URL) throws -> AudioAnalysis {
        try evidence(fileURLs: [fileURL]).analysis()
    }

    public static func analyze(fileURLs: [URL]) throws -> AudioAnalysis {
        try evidence(fileURLs: fileURLs).analysis()
    }

    /// Evidence from one or more preview clips of the same song. Clips that fail
    /// to decode are skipped as long as one works.
    ///
    /// `liveChunkSeconds` is for testing the live path: each clip is cut into
    /// chunks of that length and added the way captured audio would be.
    public static func evidence(fileURLs: [URL], liveChunkSeconds: Double? = nil) throws -> SongEvidence {
        var evidence = SongEvidence()
        var lastError: Error = AnalysisError.unreadableAudio
        for url in fileURLs {
            do {
                let (samples, sampleRate) = try decodeMono(url)
                if let seconds = liveChunkSeconds {
                    let size = Int(seconds * sampleRate)
                    var start = 0
                    while samples.count - start >= size {
                        try evidence.add(samples: Array(samples[start..<start + size]), sampleRate: sampleRate, live: true)
                        start += size
                    }
                } else {
                    try evidence.add(samples: samples, sampleRate: sampleRate, live: false)
                }
            } catch {
                lastError = error
            }
        }
        guard !evidence.isEmpty else { throw lastError }
        return evidence
    }

    /// Raw network output for one clip, for checking the Swift port against Python.
    public static func keyLogits(fileURL: URL) throws -> [Float] {
        let (samples, sampleRate) = try decodeMono(fileURL)
        let spec = spectra(samples, sampleRate: sampleRate)
        let (_, tuning) = extractPeaks(spec, sampleRate: sampleRate, lowHz: 40, highHz: 2500)
        return KeyNet.shared?.logits(spectrogram: logSpectrogram(spec, sampleRate: sampleRate, tuning: tuning)) ?? []
    }

    // MARK: - Decoding

    static func decodeMono(_ url: URL) throws -> ([Float], Double) {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw AnalysisError.unreadableAudio }
        let format = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)
        else { throw AnalysisError.unreadableAudio }
        do { try file.read(into: buffer) } catch { throw AnalysisError.unreadableAudio }
        guard let channels = buffer.floatChannelData else { throw AnalysisError.unreadableAudio }

        let n = Int(buffer.frameLength)
        let channelCount = Int(format.channelCount)
        var mono = [Float](repeating: 0, count: n)
        for c in 0..<channelCount {
            vDSP_vadd(mono, 1, channels[c], 1, &mono, 1, vDSP_Length(n))
        }
        var scale = 1 / Float(channelCount)
        vDSP_vsmul(mono, 1, &scale, &mono, 1, vDSP_Length(n))
        return (mono, format.sampleRate)
    }

    // MARK: - Chroma

    struct Peak { var midi: Double; var mag: Float }

    static let fftSize = 16384
    static let fftHop = 4096

    /// Magnitude spectra for overlapping frames, kept up to `maxHz`.
    static func spectra(_ samples: [Float], sampleRate: Double, maxHz: Double = 4400) -> [[Float]] {
        let fft = FFT(size: fftSize)
        let keep = min(fftSize / 2, Int(maxHz / (sampleRate / Double(fftSize))) + 2)
        var out: [[Float]] = []
        var start = 0
        while start + fftSize <= samples.count {
            let mags = samples.withUnsafeBufferPointer { fft.magnitudes(of: $0.baseAddress! + start) }
            out.append(Array(mags[0..<keep]))
            start += fftHop
        }
        return out
    }

    /// Spectral peaks per frame (with interpolated pitch) plus the recording's
    /// tuning offset in semitones (-0.5...0.5).
    static func extractPeaks(_ spectra: [[Float]], sampleRate: Double, lowHz: Double, highHz: Double) -> ([[Peak]], Double) {
        let binHz = sampleRate / Double(fftSize)
        let lowBin = max(2, Int(lowHz / binHz))
        let highBin = min((spectra.first?.count ?? 3) - 2, Int(highHz / binHz))

        var frames: [[Peak]] = []
        for mags in spectra {
            var threshold: Float = 0
            vDSP_meanv(Array(mags[lowBin...highBin]), 1, &threshold, vDSP_Length(highBin - lowBin + 1))
            threshold *= 3

            var peaks: [Peak] = []
            for k in lowBin...highBin {
                let m = mags[k]
                guard m > threshold, m > mags[k - 1], m >= mags[k + 1] else { continue }
                // Parabolic interpolation on the log magnitude for a finer frequency.
                let a = log(Double(mags[k - 1]) + 1e-9)
                let b = log(Double(m) + 1e-9)
                let c = log(Double(mags[k + 1]) + 1e-9)
                let denom = a - 2 * b + c
                let offset = denom == 0 ? 0 : 0.5 * (a - c) / denom
                let freq = (Double(k) + offset) * binHz
                let midi = 69 + 12 * log2(freq / 440)
                peaks.append(Peak(midi: midi, mag: m))
            }
            frames.append(peaks)
        }

        // Tuning: weighted circular mean of each peak's distance from equal temperament.
        var sx = 0.0, sy = 0.0
        for peaks in frames {
            for p in peaks {
                let angle = 2 * Double.pi * (p.midi - p.midi.rounded())
                let w = Double(p.mag)
                sx += w * cos(angle)
                sy += w * sin(angle)
            }
        }
        return (frames, atan2(sy, sx) / (2 * Double.pi))
    }

    public static let logBinsPerOctave = 24
    public static let logBinCount = 144 // 6 octaves from A1 (55 Hz)

    /// Log-frequency spectrogram for the key network: frames x 144 quarter-tone
    /// bands from A1, centred on the recording's own tuning, ~5.4 frames a second.
    /// Values are linear magnitude; the model applies the log.
    static func logSpectrogram(_ spectra: [[Float]], sampleRate: Double, tuning: Double) -> [[Float]] {
        let binHz = sampleRate / Double(fftSize)
        let maxBin = (spectra.first?.count ?? 1) - 1
        func centre(_ k: Int) -> Double { 55 * pow(2, (Double(k) + tuning * 2) / Double(logBinsPerOctave)) }

        // Triangular filters in log frequency. Bass filters are narrower than one
        // FFT bin, so those read the interpolated magnitude at their centre.
        struct Band { var bins: [(Int, Float)] }
        let bands: [Band] = (0..<logBinCount).map { k in
            let lo = centre(k - 1) / binHz, mid = centre(k) / binHz, hi = centre(k + 1) / binHz
            var taps: [(Int, Float)] = []
            let first = Int(lo.rounded(.up)), last = Int(hi.rounded(.down))
            if last - first >= 1 {
                var total: Float = 0
                for b in first...min(last, maxBin) {
                    let x = Double(b)
                    let w = Float(x <= mid ? (x - lo) / (mid - lo) : (hi - x) / (hi - mid))
                    if w > 0 { taps.append((b, w)); total += w }
                }
                if total > 0 { taps = taps.map { ($0.0, $0.1 / total) } }
            }
            if taps.isEmpty {
                let b = min(Int(mid), maxBin - 1)
                let frac = Float(mid - Double(b))
                taps = [(b, 1 - frac), (b + 1, frac)]
            }
            return Band(bins: taps)
        }

        let filtered = spectra.map { mags in
            bands.map { band in band.bins.reduce(Float(0)) { $0 + mags[$1.0] * $1.1 } }
        }
        // Average neighbouring frames: half the frame rate, a bit less noise.
        var out: [[Float]] = []
        var i = 0
        while i + 1 < filtered.count {
            out.append(zip(filtered[i], filtered[i + 1]).map { ($0 + $1) / 2 })
            i += 2
        }
        return out
    }

    /// Everything the experiments need from one clip.
    public static func exportFeatures(fileURL: URL) throws -> (pitch: [[Float]], logSpec: [[Float]], tuning: Double, tempo: [Float], bpm: Double) {
        let (samples, sampleRate) = try decodeMono(fileURL)
        guard samples.count > Int(sampleRate * 5) else { throw AnalysisError.tooShort }
        let spec = spectra(samples, sampleRate: sampleRate)
        let (pitch, tuning) = pitchFrames(spec, sampleRate: sampleRate)
        return (pitch, logSpectrogram(spec, sampleRate: sampleRate, tuning: tuning), tuning,
                TempoFinder.features(samples, sampleRate: sampleRate), TempoFinder.estimate(samples, sampleRate: sampleRate))
    }

    public static let pitchLow = 28 // MIDI E1
    public static let pitchCount = 72

    /// Tuning-corrected semitone spectrogram: frames x 72 bins from MIDI 28 (E1),
    /// each the summed magnitude of the peaks that land on that note.
    static func pitchFrames(_ spectra: [[Float]], sampleRate: Double) -> (frames: [[Float]], tuning: Double) {
        let (peakFrames, tuning) = extractPeaks(spectra, sampleRate: sampleRate, lowHz: 40, highHz: 2500)
        let frames = peakFrames.map { peaks -> [Float] in
            var bins = [Float](repeating: 0, count: pitchCount)
            for p in peaks {
                let i = Int((p.midi - tuning).rounded()) - pitchLow
                if i >= 0 && i < pitchCount { bins[i] += p.mag }
            }
            return bins
        }
        return (frames, tuning)
    }

    /// Pitch class profile from the spectral peaks: how much each note shows up,
    /// normalised so the strongest is 1.
    static func chromagram(_ frames: [[Peak]], tuning: Double) -> [Float] {
        // Second pass: fold peaks into pitch classes, normalise each frame so loud
        // passages don't drown out quiet ones.
        var total = [Float](repeating: 0, count: 12)
        for peaks in frames {
            var frameChroma = [Float](repeating: 0, count: 12)
            for p in peaks {
                let pc = ((Int((p.midi - tuning).rounded()) % 12) + 12) % 12
                frameChroma[pc] += sqrt(p.mag)
            }
            if let mx = frameChroma.max(), mx > 0 {
                for i in 0..<12 { total[i] += frameChroma[i] / mx }
            }
        }
        if let mx = total.max(), mx > 0 {
            for i in 0..<12 { total[i] /= mx }
        }
        return total
    }
}

// MARK: - Key finding

enum KeyFinder {
    // Albrecht & Shanahan (2013) profiles, derived from a pop/classical corpus.
    static let majorProfile: [Double] = [0.238, 0.006, 0.111, 0.006, 0.137, 0.094, 0.016, 0.214, 0.009, 0.080, 0.008, 0.081]
    static let minorProfile: [Double] = [0.220, 0.006, 0.104, 0.123, 0.019, 0.103, 0.012, 0.214, 0.062, 0.022, 0.061, 0.052]

    /// Ranks keys from the network's 24 logits (0-11 major from C, 12-23 minor).
    /// Scores are softmax probabilities.
    static func rank(logits: [Float]) -> [KeyCandidate] {
        let mx = logits.max() ?? 0
        let exps = logits.map { exp(Double($0 - mx)) }
        let total = exps.reduce(0, +)
        return (0..<24)
            .map { KeyCandidate(key: MusicalKey(tonic: $0 % 12, isMinor: $0 >= 12), score: exps[$0] / total) }
            .sorted { $0.score > $1.score }
    }

    static func rank(chroma: [Float]) -> [KeyCandidate] {
        let c = chroma.map(Double.init)
        var out: [KeyCandidate] = []
        for tonic in 0..<12 {
            for minor in [false, true] {
                let profile = minor ? minorProfile : majorProfile
                let rotated = (0..<12).map { profile[(($0 - tonic) % 12 + 12) % 12] }
                out.append(KeyCandidate(key: MusicalKey(tonic: tonic, isMinor: minor), score: pearson(c, rotated)))
            }
        }
        return out.sorted { $0.score > $1.score }
    }

    static func pearson(_ x: [Double], _ y: [Double]) -> Double {
        let n = Double(x.count)
        let mx = x.reduce(0, +) / n
        let my = y.reduce(0, +) / n
        var num = 0.0, dx = 0.0, dy = 0.0
        for i in 0..<x.count {
            let a = x[i] - mx, b = y[i] - my
            num += a * b
            dx += a * a
            dy += b * b
        }
        return num / max(1e-12, sqrt(dx * dy))
    }
}

// MARK: - Tempo

public enum TempoFinder {
    public static let gridBins = 96            // tempogram bins: 30 BPM upward, 24 per octave
    static let gridLowBPM = 30.0
    static func gridBPM(_ i: Double) -> Double { gridLowBPM * pow(2, i / 24) }

    struct Onsets {
        var full: [Double], low: [Double], high: [Double]
        var frameRate: Double
    }

    /// Spectral-flux onset envelopes (all frequencies, below ~200 Hz, above ~2 kHz)
    /// with the slowly varying part removed.
    static func onsets(_ samples: [Float], sampleRate: Double) -> Onsets? {
        // Downsample to ~11 kHz; onsets don't need more.
        let factor = max(1, Int(sampleRate / 11025))
        let sr = sampleRate / Double(factor)
        let count = samples.count / factor
        var down = [Float](repeating: 0, count: count)
        samples.withUnsafeBufferPointer { src in
            for i in 0..<count {
                var acc: Float = 0
                for j in 0..<factor { acc += src[i * factor + j] }
                down[i] = acc / Float(factor)
            }
        }

        let n = 1024
        let hop = 128
        let fft = FFT(size: n)
        let frameRate = sr / Double(hop)
        let lowEnd = max(2, Int(200 / (sr / Double(n))))
        let highStart = Int(2000 / (sr / Double(n)))
        var prev = [Float](repeating: 0, count: n / 2)
        var full: [Double] = [], low: [Double] = [], high: [Double] = []
        var start = 0
        while start + n <= down.count {
            var mags = down.withUnsafeBufferPointer { fft.magnitudes(of: $0.baseAddress! + start) }
            for i in 0..<mags.count { mags[i] = log1p(100 * mags[i]) }
            var f: Float = 0, l: Float = 0, h: Float = 0
            for i in 1..<mags.count {
                let d = max(0, mags[i] - prev[i])
                f += d
                if i < lowEnd { l += d } else if i >= highStart { h += d }
            }
            full.append(Double(f)); low.append(Double(l)); high.append(Double(h))
            prev = mags
            start += hop
        }
        guard full.count > 200 else { return nil }

        // Remove the slowly varying part so the ACF sees beats, not loudness.
        func detrend(_ flux: [Double]) -> [Double] {
            let win = Int(frameRate * 0.4)
            var out = [Double](repeating: 0, count: flux.count)
            var running = 0.0
            for i in 0..<flux.count {
                running += flux[i]
                if i >= win { running -= flux[i - win] }
                out[i] = max(0, flux[i] - running / Double(min(i + 1, win)))
            }
            return out
        }
        return Onsets(full: detrend(full), low: detrend(low), high: detrend(high), frameRate: frameRate)
    }

    static func autocorrelation(_ x: [Double], maxLag: Int) -> [Double] {
        var out = [Double](repeating: 0, count: maxLag + 1)
        for lag in 0...maxLag where lag < x.count {
            var s = 0.0
            for i in 0..<(x.count - lag) { s += x[i] * x[i + lag] }
            out[lag] = s / Double(x.count - lag)
        }
        return out
    }

    /// Autocorrelation resampled onto the log-spaced BPM grid, scaled by lag 0.
    static func tempogram(_ acf: [Double], frameRate: Double) -> [Float] {
        let zero = max(acf[0], 1e-12)
        return (0..<gridBins).map { i in
            let lag = 60 * frameRate / gridBPM(Double(i))
            let a = Int(lag)
            guard a + 1 < acf.count else { return 0 }
            let frac = lag - Double(a)
            return Float((acf[a] * (1 - frac) + acf[a + 1] * frac) / zero)
        }
    }

    /// Tempogram features for the tempo model: full, low and high band, 96 bins each.
    static func features(_ samples: [Float], sampleRate: Double) -> [Float] {
        guard let o = onsets(samples, sampleRate: sampleRate) else { return [Float](repeating: 0, count: 3 * gridBins) }
        let maxLag = Int(60 * o.frameRate / gridLowBPM) + 2
        return [o.full, o.low, o.high].flatMap { tempogram(autocorrelation($0, maxLag: maxLag), frameRate: o.frameRate) }
    }

    /// What one clip contributes to the tempo decision.
    struct Evidence {
        var onsets: Onsets
        var acf: [Double]       // full band, fine lags
        var logits: [Float]     // model scores over the BPM grid (empty without a model)
    }

    static func evidence(_ samples: [Float], sampleRate: Double) -> Evidence? {
        guard let o = onsets(samples, sampleRate: sampleRate) else { return nil }
        let maxLag = Int(60 * o.frameRate / gridLowBPM) + 2
        let acf = autocorrelation(o.full, maxLag: 4 * maxLag)
        var logits: [Float] = []
        if let net = TempoNet.shared {
            let feats = [o.full, o.low, o.high].enumerated().flatMap { i, band in
                tempogram(i == 0 ? acf : autocorrelation(band, maxLag: maxLag), frameRate: o.frameRate)
            }
            logits = net.logits(features: feats)
        }
        return Evidence(onsets: o, acf: acf, logits: logits)
    }

    static func estimate(_ samples: [Float], sampleRate: Double) -> Double {
        guard let e = evidence(samples, sampleRate: sampleRate) else { return 0 }
        return estimate(e, logits: e.logits)
    }

    /// BPM for a clip. With model scores (possibly averaged over several clips)
    /// the model picks the tempo region and the clip's autocorrelation gives the
    /// exact figure; without them it falls back to the autocorrelation alone.
    static func estimate(_ e: Evidence, logits: [Float]) -> Double {
        let frameRate = e.onsets.frameRate
        let acf = e.acf
        func at(_ lag: Int) -> Double { lag < acf.count ? acf[lag] : 0 }
        func comb(_ lag: Int) -> Double { at(lag) + 0.5 * at(2 * lag) + 0.25 * at(3 * lag) + 0.25 * at(4 * lag) }

        var minLag = Int(60 * frameRate / 210)
        var maxLag = Int(60 * frameRate / 55)
        var usePrior = true
        if logits.count == gridBins, let best = logits.indices.max(by: { logits[$0] < logits[$1] }) {
            // Search only around the model's bin (a bin and a half either side).
            maxLag = Int((60 * frameRate / gridBPM(Double(best) - 1.5)).rounded(.up))
            minLag = max(2, Int(60 * frameRate / gridBPM(Double(best) + 1.5)))
            usePrior = false
        }

        var scores = [Double](repeating: 0, count: maxLag + 2)
        for lag in minLag...maxLag {
            let bpm = 60 * frameRate / Double(lag)
            // Without a model, a prior centred on ~115 BPM settles octave errors.
            let prior = usePrior ? exp(-0.5 * pow(log2(bpm / 115) / 0.9, 2)) : 1
            scores[lag] = comb(lag) * prior
        }

        var bestLag = minLag
        for lag in minLag...maxLag where scores[lag] > scores[bestLag] { bestLag = lag }

        var refined = Double(bestLag)
        if bestLag > minLag && bestLag < maxLag {
            let a = scores[bestLag - 1], b = scores[bestLag], c = scores[bestLag + 1]
            let denom = a - 2 * b + c
            if denom < 0 { refined += 0.5 * (a - c) / denom }
        }
        return 60 * frameRate / refined
    }
}

// MARK: - FFT helper

final class FFT {
    let size: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private let window: [Float]

    init(size: Int) {
        self.size = size
        log2n = vDSP_Length(log2(Double(size)))
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Magnitude spectrum (size / 2 bins) of `size` samples starting at `ptr`.
    func magnitudes(of ptr: UnsafePointer<Float>) -> [Float] {
        let half = size / 2
        var windowed = [Float](repeating: 0, count: size)
        vDSP_vmul(ptr, 1, window, 1, &windowed, 1, vDSP_Length(size))

        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                split.imagp[0] = 0 // packed Nyquist term, not useful here
                vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }
        return mags
    }
}
