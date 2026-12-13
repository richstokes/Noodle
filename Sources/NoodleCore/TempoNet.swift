import Accelerate
import Foundation

/// Forward pass for the tempo model trained by eval/train_tempo.py: a small
/// fully connected network from three 96-bin tempograms to a score per BPM bin.
struct TempoNet {
    struct Layer {
        var outCount: Int, inCount: Int
        var weights: [Float] // out x in
        var bias: [Float]
    }

    let layers: [Layer]

    static let shared: TempoNet? = {
        guard let data = Data(base64Encoded: TempoNetWeights.base64) else { return nil }
        return TempoNet(data: data)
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
            let out = data.subdata(in: offset..<offset + 4 * n).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            offset += 4 * n
            return out
        }
        guard let count = int() else { return nil }
        var layers: [Layer] = []
        for _ in 0..<count {
            guard let o = int(), let i = int(), let w = floats(o * i), let b = floats(o) else { return nil }
            layers.append(Layer(outCount: o, inCount: i, weights: w, bias: b))
        }
        self.layers = layers
    }

    /// Scores over the tempogram's BPM grid.
    func logits(features: [Float]) -> [Float] {
        var x = features
        for (n, layer) in layers.enumerated() {
            guard x.count == layer.inCount else { return [] }
            var y = layer.bias
            vDSP_mmul(layer.weights, 1, x, 1, &y, 1, vDSP_Length(layer.outCount), 1, vDSP_Length(layer.inCount))
            vDSP_vadd(y, 1, layer.bias, 1, &y, 1, vDSP_Length(layer.outCount))
            if n < layers.count - 1 {
                for i in 0..<y.count where y[i] < 0 { y[i] = expm1(y[i]) } // ELU
            }
            x = y
        }
        return x
    }
}
