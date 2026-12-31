import Foundation

/// NeMo log-mel features (port of SubThx `mel.rs`): pre-emphasis 0.97, centred
/// 512-point STFT with a 400-sample Hann window, hop 160, per-bin normalisation.
struct NemoMel: Sendable {
    static let bins = 80
    private static let size = 512
    private static let hop = 160

    /// [257 spectrum bins][80 mel bins]
    let filters: [Float]

    init?(npy data: Data) {
        let bytes = [UInt8](data)
        let count = (Self.size / 2 + 1) * Self.bins
        guard bytes.count > 10, bytes[0] == 0x93, Array(bytes[1..<6]) == Array("NUMPY".utf8), bytes[6] == 1 else { return nil }
        let start = 10 + Int(bytes[8]) + Int(bytes[9]) << 8
        guard bytes.count == start + count * 4 else { return nil }
        filters = (0..<count).map { index in
            let o = start + index * 4
            let bits = UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
            return Float(bitPattern: bits)
        }
    }

    /// Returns `80 * frames` values (mel bin, then time) and the number of valid frames.
    func features(_ samples: [Float]) -> (values: [Float], frames: Int, valid: Int) {
        let n = Self.size, bins = Self.bins
        let valid = samples.count / Self.hop
        let frames = valid + 1
        var output = [Float](repeating: 0, count: bins * frames)
        guard valid > 1 else { return (output, frames, 0) }

        var signal = [Float](repeating: 0, count: samples.count + n)
        for i in samples.indices {
            signal[n / 2 + i] = samples[i] - 0.97 * (i == 0 ? 0 : samples[i - 1])
        }
        var window = [Double](repeating: 0, count: n)
        for i in 0..<400 { window[56 + i] = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / 399) }
        let cosines = (0..<n / 2).map { cos(-2 * Double.pi * Double($0) / Double(n)) }
        let sines = (0..<n / 2).map { sin(-2 * Double.pi * Double($0) / Double(n)) }
        let reversed = (0..<n).map { index in
            (0..<9).reduce(0) { $0 | (((index >> $1) & 1) << (8 - $1)) }
        }
        // Each spectrum bin feeds only two or three mel bins.
        let spans: [Range<Int>] = (0...n / 2).map { k in
            let row = filters[k * bins..<(k + 1) * bins]
            guard let low = row.firstIndex(where: { $0 != 0 }), let high = row.lastIndex(where: { $0 != 0 }) else { return 0..<0 }
            return (low - k * bins)..<(high - k * bins + 1)
        }

        var real = [Double](repeating: 0, count: n)
        var imaginary = [Double](repeating: 0, count: n)
        var mel = [Float](repeating: 0, count: valid * bins)
        for frame in 0..<valid {
            let offset = frame * Self.hop
            for i in 0..<n {
                real[reversed[i]] = Double(signal[offset + i]) * window[i]
                imaginary[i] = 0
            }
            var length = 2
            while length <= n {
                let half = length / 2, step = n / length
                for start in stride(from: 0, to: n, by: length) {
                    for j in 0..<half {
                        let a = start + j, b = a + half
                        let wr = cosines[j * step], wi = sines[j * step]
                        let tr = real[b] * wr - imaginary[b] * wi
                        let ti = real[b] * wi + imaginary[b] * wr
                        real[b] = real[a] - tr
                        imaginary[b] = imaginary[a] - ti
                        real[a] += tr
                        imaginary[a] += ti
                    }
                }
                length *= 2
            }
            for k in 0...n / 2 {
                let power = Float(real[k] * real[k] + imaginary[k] * imaginary[k])
                for bin in spans[k] { mel[frame * bins + bin] += power * filters[k * bins + bin] }
            }
        }

        let floor = Float(1) / Float(1 << 24)
        for i in mel.indices { mel[i] = log(mel[i] + floor) }
        for bin in 0..<bins {
            var sum = 0.0
            for frame in 0..<valid { sum += Double(mel[frame * bins + bin]) }
            let mean = sum / Double(valid)
            var squares = 0.0
            for frame in 0..<valid {
                let difference = Double(mel[frame * bins + bin]) - mean
                squares += difference * difference
            }
            let scale = (squares / Double(valid - 1)).squareRoot() + 1e-5
            for frame in 0..<valid {
                output[bin * frames + frame] = Float((Double(mel[frame * bins + bin]) - mean) / scale)
            }
        }
        return (output, frames, valid)
    }
}
