import Accelerate
import Foundation

/// Forward pass for the key-detection network trained by eval/train_cnn.py.
///
/// The network is a small stack of convolutions over a log-frequency spectrogram
/// (time x 144 quarter-tone bands from A1). Its last layer gives a (major, minor)
/// score for each of 72 semitone positions; scores an octave apart are averaged
/// to get one score per key.
struct KeyNet {
    struct Layer {
        var outC: Int, inC: Int, kh: Int, kw: Int
        var poolT: Int, poolF: Int
        var elu: Bool
        var weights: [Float] // out, in, kh, kw
        var bias: [Float]
    }

    let layers: [Layer]

    /// Loaded once from the weights embedded in KeyNetWeights.swift.
    static let shared: KeyNet? = {
        guard let data = Data(base64Encoded: KeyNetWeights.base64) else { return nil }
        return KeyNet(data: data)
    }()

    init?(data: Data) {
        var offset = 0
        func int() -> Int? {
            guard offset + 4 <= data.count else { return nil }
            let v = data.subdata(in: offset..<offset + 4).withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
            offset += 4
            return Int(Int32(littleEndian: v))
        }
        func floats(_ n: Int) -> [Float]? {
            guard n >= 0, offset + 4 * n <= data.count else { return nil }
            let out = data.subdata(in: offset..<offset + 4 * n).withUnsafeBytes { raw in
                Array(raw.bindMemory(to: Float.self))
            }
            offset += 4 * n
            return out
        }
        guard let count = int() else { return nil }
        var layers: [Layer] = []
        for _ in 0..<count {
            guard let o = int(), let i = int(), let kh = int(), let kw = int(),
                  let pt = int(), let pf = int(), let elu = int(),
                  let w = floats(o * i * kh * kw), let b = floats(o)
            else { return nil }
            layers.append(Layer(outC: o, inC: i, kh: kh, kw: kw, poolT: pt, poolF: pf, elu: elu != 0, weights: w, bias: b))
        }
        self.layers = layers
    }

    /// Scores for the 24 keys: index 0-11 major (C first), 12-23 minor.
    func logits(spectrogram: [[Float]]) -> [Float] {
        var t = spectrogram.count
        var f = spectrogram.first?.count ?? 0
        guard t >= 8, f == AudioAnalyzer.logBinCount else { return [Float](repeating: 0, count: 24) }

        // channels x time x freq, flattened
        var c = 1
        var x = [Float](repeating: 0, count: t * f)
        for (i, row) in spectrogram.enumerated() {
            for j in 0..<f { x[i * f + j] = log1p(row[j]) }
        }

        for layer in layers {
            x = Self.conv(x, c: c, t: t, f: f, layer: layer)
            c = layer.outC
            if layer.elu {
                for i in 0..<x.count where x[i] < 0 { x[i] = expm1(x[i]) }
            }
            if layer.poolT > 1 || layer.poolF > 1 {
                (x, t, f) = Self.maxPool(x, c: c, t: t, f: f, pt: layer.poolT, pf: layer.poolF)
            }
        }

        // x is 2 x t x 72. Mean over time, then fold octaves (position 0 is A).
        guard c == 2, f == 72 else { return [Float](repeating: 0, count: 24) }
        var out = [Float](repeating: 0, count: 24)
        for mode in 0..<2 {
            for pos in 0..<f {
                var sum: Float = 0
                for ti in 0..<t { sum += x[(mode * t + ti) * f + pos] }
                let pitchClass = (pos + 9) % 12
                out[mode * 12 + pitchClass] += sum / Float(t) / 6
            }
        }
        return out
    }

    /// Same-padded 2D convolution. Each kernel tap is one scaled add of a shifted
    /// row, which lets vDSP do the inner loop.
    private static func conv(_ x: [Float], c: Int, t: Int, f: Int, layer: Layer) -> [Float] {
        let plane = t * f
        var out = [Float](repeating: 0, count: layer.outC * plane)
        let padT = layer.kh / 2, padF = layer.kw / 2

        x.withUnsafeBufferPointer { xp in
            out.withUnsafeMutableBufferPointer { op in
                DispatchQueue.concurrentPerform(iterations: layer.outC) { o in
                    let dst = op.baseAddress! + o * plane
                    var bias = layer.bias[o]
                    vDSP_vfill(&bias, dst, 1, vDSP_Length(plane))
                    for i in 0..<layer.inC {
                        let src = xp.baseAddress! + i * plane
                        for ky in 0..<layer.kh {
                            let dy = ky - padT
                            let rowStart = max(0, -dy), rowEnd = min(t, t - dy)
                            guard rowStart < rowEnd else { continue }
                            for kx in 0..<layer.kw {
                                var w = layer.weights[((o * layer.inC + i) * layer.kh + ky) * layer.kw + kx]
                                if w == 0 { continue }
                                let dx = kx - padF
                                let colStart = max(0, -dx), colEnd = min(f, f - dx)
                                guard colStart < colEnd else { continue }
                                let n = vDSP_Length(colEnd - colStart)
                                for row in rowStart..<rowEnd {
                                    let s = src + (row + dy) * f + colStart + dx
                                    let d = dst + row * f + colStart
                                    vDSP_vsma(s, 1, &w, d, 1, d, 1, n)
                                }
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    private static func maxPool(_ x: [Float], c: Int, t: Int, f: Int, pt: Int, pf: Int) -> ([Float], Int, Int) {
        let nt = t / pt, nf = f / pf
        var out = [Float](repeating: -.greatestFiniteMagnitude, count: c * nt * nf)
        for ch in 0..<c {
            for ti in 0..<nt {
                for fi in 0..<nf {
                    var m = -Float.greatestFiniteMagnitude
                    for a in 0..<pt {
                        for b in 0..<pf {
                            m = max(m, x[(ch * t + ti * pt + a) * f + fi * pf + b])
                        }
                    }
                    out[(ch * nt + ti) * nf + fi] = m
                }
            }
        }
        return (out, nt, nf)
    }
}
